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
--           auth_method = "api_key", -- "api_key", "bearer", "cookie" or "basic"
--           token = vim.env.ES_API_KEY,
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
local http = require("lens.core.http")
local languages = require("lens.core.languages")
local kql = require("lens.core.languages.kql_parser")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local transformers = require("lens.transformers")

---@class LensElasticsearchSource : LensHttpSource
---@field index? string Index pattern, default "*"
---@field time_field? string Default "@timestamp"
---@field space? string Kibana only

---@alias LensEsQuery table<string, any> A piece of query DSL

local M = { languages = { languages.kql, languages.lucene } }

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
---@param language string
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

	if req.range.from or req.range.to then
		filter[#filter + 1] = {
			range = {
				[field] = {
					gte = req.range.from and time.iso(req.range.from) or nil,
					lte = req.range.to and time.iso(req.range.to) or nil,
					format = "strict_date_optional_time",
				},
			},
		}
	end

	for _, f in ipairs(req.filters) do
		table.insert(f.negate and must_not or filter, match(f))
	end

	return {
		size = req.size,
		from = req.cursor or 0,
		sort = { { [field] = { order = req.sort, unmapped_type = "boolean" } } },
		query = { bool = { must = clause and { clause } or {}, filter = filter, must_not = must_not } },
	}
end

---@param source LensElasticsearchSource
---@param target string|nil
---@return string
local function index(source, target)
	return target or source.index or "*"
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
local function send(source, method, path, body, on_done)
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

---@param source LensElasticsearchSource
---@param hit { _id: string, _index: string, _source?: table<string, any> }
---@return LensRecord
local function to_record(source, hit)
	local fields = record.flatten(hit._source or {})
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

	local path = "/" .. index(source, req.target) .. "/_search?ignore_unavailable=true"
	return send(source, "POST", path, body, function(rerr, data)
		if not data then
			return on_done(rerr)
		end

		local records = {}
		for _, hit in ipairs(data.hits.hits) do
			records[#records + 1] = to_record(source, hit)
		end

		-- TODO: Past 10,000 hits Elasticsearch stops counting and sends relation = "gte",
		-- so `total` is only a lower bound. Show it as "100+" pages some day.
		local total = (data.hits.total or {}).value
		local from = req.cursor or 0
		local nxt = from + #records
		local more = #records >= req.size and (total == nil or nxt < total)

		local warning
		local shards = data._shards
		if shards.failed > 0 then
			warning = string.format("%d of %d shards failed", shards.failed, shards.total)
		end

		on_done(nil, {
			records = transformers.run(records, source.transform, source),
			total = total,
			next = more and nxt or nil,
			warning = warning,
		})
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
---@param on_done fun(err: string|nil, targets: { name: string, description?: string }[]|nil)
---@return fun()|nil cancel
function M.targets(source, on_done)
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
