-- Elasticsearch, OpenSearch and Kibana. Kibana is searched through its console proxy.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       elasticsearch = {
--         ---@type LensElasticsearchSource
--         prod = {
--           url = "https://es.example.com:9200",
--           index = "logs-*", -- default "*"
--           -- time_field = "@timestamp", -- default
--           auth = { type = "api_key", token = vim.env.ES_API_KEY }, -- or "bearer", "cookie", "basic", "oauth"
--           -- transport = { type = "mcp" }, -- url is an MCP server with a search tool
--         },
--       },
--       kibana = {
--         ---@type LensElasticsearchSource
--         work = {
--           url = "https://kibana.example.com",
--           -- space = "ops", -- Kibana space
--         },
--       },
--     },
--   })

local client = require("lens.providers.client")
local config = require("lens.config")
local http = require("lens.core.http")
local languages = require("lens.core.languages")
local kql = require("lens.core.languages.kql_parser")
local mcp = require("lens.providers.mcp")
local parse = require("lens.core.logs.parse")
local time = require("lens.core.logs.time")
local transformers = require("lens.transformers")

---@class LensElasticsearchSource : LensHttpSource
---@field index? string Index pattern, default "*"
---@field time_field? string Default "@timestamp"
---@field space? string Kibana only
---@field transport? LensTransport Go through the MCP server at `url`, its `search` tool or GenericOpenSearchApiTool for OpenSearch

---@alias LensEsQuery table<string, any> A piece of query DSL

local M = { languages = { languages.kql, languages.lucene }, transport = "mcp" }

local OPS = { [">"] = "gt", [">="] = "gte", ["<"] = "lt", ["<="] = "lte" }

---Escape query_string syntax but keep * wildcards.
---@param value string
---@return string
local function escape(value)
	return (value:gsub('[%+%-=&|><!%(%){}%[%]%^"~%?:\\/ ]', "\\%0"))
end

---@param node LensQueryNode
---@return LensEsQuery
local function compile(node)
	local kind = node.kind
	if kind == "and" then
		return { bool = { filter = vim.tbl_map(compile, node.items) } }
	elseif kind == "or" then
		return { bool = { should = vim.tbl_map(compile, node.items), minimum_should_match = 1 } }
	elseif kind == "not" then
		return { bool = { must_not = { compile(node.item) } } }
	elseif kind == "exists" then
		return { exists = { field = node.field } }
	elseif kind == "range" then
		return { range = { [node.field] = { [OPS[node.op]] = node.value } } }
	end

	local field = node.field
	if node.wildcard then
		return {
			query_string = {
				query = escape(node.value),
				fields = field and { field } or nil,
				analyze_wildcard = true,
			},
		}
	end

	if field == nil or field:find("*", 1, true) then
		return {
			multi_match = {
				query = node.value,
				type = node.phrase and "phrase" or "best_fields",
				lenient = true,
				fields = field and { field } or nil,
			},
		}
	end

	if node.phrase then
		return { match_phrase = { [field] = node.value } }
	end

	return { match = { [field] = { query = node.value, lenient = true } } }
end

---@param filter LensFilter
---@return LensEsQuery
local function match(filter)
	if filter.value == nil then
		return { exists = { field = filter.field } }
	end

	return { match_phrase = { [filter.field] = filter.value } }
end

---@param text string
---@param language LensLanguageName
---@return LensEsQuery|nil clause
---@return string|nil err
local function clause_of(text, language)
	text = vim.trim(text)
	if text == "" then
		return nil
	end

	if language == "lucene" then
		return { query_string = { query = text, analyze_wildcard = true } }
	end

	local node, err = kql.parse(text)
	if err then
		return nil, err
	end

	return node and compile(node)
end

---@param source LensElasticsearchSource
---@return string
local function time_field(source)
	return source.time_field or "@timestamp"
end

---@param source LensElasticsearchSource
---@param range LensRange
---@return LensEsQuery|nil
local function range_filter(source, range)
	if not (range.from or range.to) then
		return nil
	end

	return {
		range = {
			[time_field(source)] = {
				gte = range.from and time.iso(range.from) or nil,
				lte = range.to and time.iso(range.to) or nil,
				format = "strict_date_optional_time",
			},
		},
	}
end

---@param source LensElasticsearchSource
---@param req LensRequest
---@return LensEsQuery|nil body
---@return string|nil err
local function search_body(source, req)
	local clause, err = clause_of(req.query, req.language)
	if err then
		return nil, err
	end

	local field = time_field(source)
	local filter, must_not = {}, {}
	filter[#filter + 1] = range_filter(source, req.range)

	for _, f in ipairs(req.filters) do
		table.insert(f.negate and must_not or filter, match(f))
	end

	return {
		-- One extra hit tells whether there is a next page.
		size = req.size + 1,
		search_after = req.cursor,
		track_total_hits = true,
		-- _doc breaks ties, so logs with the same time are not skipped or shown twice between pages.
		sort = { { [field] = { order = req.sort, unmapped_type = "boolean" } }, { _doc = req.sort } },
		query = { bool = { must = clause and { clause } or {}, filter = filter, must_not = must_not } },
	}
end

---@param source LensElasticsearchSource
---@param target string|nil
---@return string
local function index(source, target)
	return target or source.index or "*"
end

---@param source LensElasticsearchSource
---@param req LensRequest
---@return string
local function search_path(source, req)
	return "/" .. index(source, req.target) .. "/_search?ignore_unavailable=true"
end

---@param res { status: integer, body: string }
---@param data table<string, any>|nil
---@return string
local function error_message(res, data)
	local err = data and data.error

	-- Elasticsearch sends an object, Kibana a string next to `message`.
	if type(err) == "table" then
		local shard = err.failed_shards and err.failed_shards[1]
		local pick = shard and shard.reason or (err.root_cause and err.root_cause[1]) or err
		local reason = pick.reason or err.reason or ""
		local cause = pick.caused_by
		if cause and cause.reason and not reason:find(cause.reason, 1, true) then
			reason = reason .. ": " .. cause.reason
		end

		return string.format("%s (%d): %s", pick.type or err.type or "error", res.status, reason)
	end

	if data and data.message then
		return string.format("HTTP %d: %s", res.status, data.message)
	end

	return http.error(res)
end

---@param source LensElasticsearchSource
---@param method string
---@param path string
---@param body LensEsQuery|nil
---@param on_done fun(err: string|nil, data: table<string, any>|nil)
---@return fun() cancel
local function send_mcp(source, method, path, body, on_done)
	if source.type == "opensearch" then
		local args = { method = method, path = path, body = body }
		return mcp.call(source, "GenericOpenSearchApiTool", args, function(err, result)
			if not result then
				return on_done(err)
			end
			-- The response comes after an "OpenSearch API Response (...):" line.
			local data, jerr = http.json(mcp.text(result):match("\n(.*)") or "")
			on_done(jerr, data)
		end)
	end

	local target = path:match("^/([^/]+)/_search")
	if not target then
		vim.schedule(function()
			on_done("not available over MCP")
		end)
		return function() end
	end

	return mcp.call(source, "search", function(schema)
		-- The query goes in the object argument, servers call it queryBody or query_body.
		local args = { index = target }
		for name, prop in pairs(schema.properties or {}) do
			if prop.type == "object" then
				args[name] = body
			end
		end
		return args
	end, function(err, result)
		if not result then
			return on_done(err)
		end

		local structured = result.structuredContent
		if type(structured) == "table" and structured.hits then
			return on_done(nil, structured)
		end
		for _, item in ipairs(result.content or {}) do
			local data = item.type == "text" and http.json(item.text)
			if data and data.hits then
				return on_done(nil, data)
			end
		end
		on_done("the MCP search tool has to return the Elasticsearch response")
	end)
end

---@param source LensElasticsearchSource
---@param method string
---@param path string
---@param body LensEsQuery|nil
---@param on_done fun(err: string|nil, data: table<string, any>|nil)
---@return fun() cancel
local function send(source, method, path, body, on_done)
	if source.transport and source.transport.type == "mcp" then
		return send_mcp(source, method, path, body, on_done)
	end

	local opts = { method = method, json = body }

	if source.type == "kibana" then
		local space = source.space and ("/s/" .. source.space) or ""
		-- Kibana 9 only serves the console proxy to requests that look like its own UI.
		local headers = { ["kbn-xsrf"] = "true", ["x-elastic-internal-origin"] = "Kibana" }
		-- The proxy passes the request on, so the real path and method go in the URL.
		opts = { method = "POST", query = { path = path, method = method }, headers = headers, json = body }
		path = space .. "/api/console/proxy"
	end

	return client.fetch(source, path, opts, function(err, res)
		if not res then
			return on_done(err)
		end

		local data, jerr = http.json(res.body)
		if res.status >= 400 then
			return on_done(error_message(res, data))
		end

		on_done(jerr, data)
	end)
end

-- The MCP search tool can't list indices, so this asks which ones hold docs in the time range.
---@param source LensElasticsearchSource
---@param req LensRequest|nil
---@param on_done fun(err: string|nil, targets: { name: string, description?: string }[]|nil)
---@return fun() cancel
local function targets_by_search(source, req, on_done)
	local range = req and req.range or {}
	if not (range.from or range.to) then
		-- Over all logs the aggregation can be too big for the server.
		range = time.resolve(config.options.range) or {}
	end
	local body = {
		size = 0,
		query = range_filter(source, range),
		aggs = { indices = { terms = { field = "_index", size = 500 } } },
	}
	return send(source, "POST", "/*/_search", body, function(err, data)
		if not data then
			return on_done(err)
		end

		local buckets = vim.tbl_get(data, "aggregations", "indices", "buckets")
		if not buckets then
			return on_done("the MCP search tool sent no aggregations")
		end

		local out = {}
		local seen = {}
		for _, bucket in ipairs(buckets) do
			-- Backing indices end in the stream name, also behind a lifecycle prefix like partial-.
			local stream = bucket.key:match("%.ds%-(.-)%-%d%d%d%d%.%d%d%.%d%d%-%d+$")
			local name = stream or bucket.key
			if not seen[name] and not name:match("^%.") then
				seen[name] = true
				out[#out + 1] = { name = name, description = stream and "data stream" or "index" }
			end
		end

		on_done(nil, out)
	end)
end

---@param source LensElasticsearchSource
---@param hit { _id: string, _index: string, _source?: table<string, any> }
---@return LensRecord
local function to_record(source, hit)
	local fields = parse.flatten(hit._source or {})
	fields._id = hit._id
	fields._index = hit._index

	return { id = hit._id, time = time.parse(fields[time_field(source)]), fields = fields, raw = hit }
end

---@param source LensElasticsearchSource
---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
---@return fun()|nil cancel
function M.search(source, req, on_done)
	local body, err = search_body(source, req)
	if not body then
		vim.schedule(function()
			on_done(err)
		end)
		return nil
	end

	return send(source, "POST", search_path(source, req), body, function(rerr, data)
		if not data then
			return on_done(rerr)
		end

		local hits = data.hits.hits
		local records = {}
		for i = 1, math.min(#hits, req.size) do
			records[i] = to_record(source, hits[i])
		end

		local warning
		local shards = data._shards
		if shards.failed > 0 then
			warning = string.format("%d of %d shards failed", shards.failed, shards.total)
		end

		on_done(nil, {
			records = transformers.run(records, source.transform, source),
			total = (data.hits.total or {}).value,
			next = #hits > req.size and hits[req.size].sort or nil,
			warning = warning,
		})
	end)
end

---@param source LensElasticsearchSource
---@param req LensRequest
---@param step integer
---@param on_done fun(err: string|nil, buckets: LensBucket[]|nil)
---@return fun()|nil cancel
function M.histogram(source, req, step, on_done)
	local body, err = search_body(source, req)
	if not body then
		vim.schedule(function()
			on_done(err)
		end)
		return nil
	end

	local aggs = { times = { date_histogram = { field = time_field(source), fixed_interval = step .. "ms" } } }
	local counts = { size = 0, query = body.query, aggs = aggs }
	return send(source, "POST", search_path(source, req), counts, function(rerr, data)
		if not data then
			return on_done(rerr)
		end

		local buckets = vim.tbl_get(data, "aggregations", "times", "buckets")
		if not buckets then
			return on_done("the MCP search tool sent no aggregations")
		end

		local out = {}
		for _, bucket in ipairs(buckets) do
			out[#out + 1] = { time = bucket.key, count = bucket.doc_count }
		end
		on_done(nil, out)
	end)
end

---@param source LensElasticsearchSource
---@param req LensRequest
---@param on_done fun(err: string|nil, fields: { name: string, type?: string }[]|nil)
---@return fun()|nil cancel
function M.fields(source, req, on_done)
	local path = "/" .. index(source, req.target) .. "/_field_caps?fields=*&ignore_unavailable=true"
	return send(source, "GET", path, nil, function(_, data)
		-- Without the names, the records still give their own fields.
		local known = {}
		for name, types in pairs(data and data.fields or {}) do
			if not name:match("^_") and not name:match("%.keyword$") then
				local tname = next(types)
				if tname ~= "object" and tname ~= "nested" then
					known[#known + 1] = { name = name, type = tname }
				end
			end
		end

		on_done(nil, known)
	end)
end

---@param source LensElasticsearchSource
---@param req LensRequest|nil
---@param on_done fun(err: string|nil, targets: { name: string, description?: string }[]|nil)
---@return fun()|nil cancel
function M.targets(source, req, on_done)
	if source.transport and source.transport.type == "mcp" and source.type ~= "opensearch" then
		return targets_by_search(source, req, on_done)
	end

	return send(source, "GET", "/_resolve/index/*", nil, function(err, data)
		if not data then
			return on_done(err)
		end

		local out = {}
		for _, ds in ipairs(data.data_streams) do
			out[#out + 1] = { name = ds.name, description = "data stream" }
		end

		for _, alias in ipairs(data.aliases) do
			if not alias.name:match("^%.") then
				out[#out + 1] = { name = alias.name, description = "alias" }
			end
		end

		for _, idx in ipairs(data.indices) do
			if not idx.name:match("^%.") and not idx.data_stream then
				out[#out + 1] = { name = idx.name, description = "index" }
			end
		end

		on_done(nil, out)
	end)
end

return M
