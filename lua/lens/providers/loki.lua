-- Grafana Loki, searched with LogQL. Lines are parsed like local logs.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       loki = {
--         ---@type LensLokiSource
--         grafana = {
--           url = "http://localhost:3100",
--           -- org_id = "tenant-1", -- tenant
--           -- transport = { type = "mcp", datasource = "loki" }, -- url is mcp-grafana, datasource is needed with more than one Loki
--         },
--       },
--     },
--   })

local client = require("lens.providers.client")
local http = require("lens.core.http")
local languages = require("lens.core.languages")
local mcp = require("lens.providers.mcp")
local parse = require("lens.core.logs.parse")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local transformers = require("lens.transformers")
local util = require("lens.core.util")

---@class LensLokiTransport : LensTransport
---@field datasource? string Grafana data source UID, default the only Loki one

---@class LensLokiSource : LensHttpSource
---@field org_id? string Tenant, sent as X-Scope-OrgID
---@field transport? LensLokiTransport Search through the `query_loki_logs` and `list_loki_label_names` tools of mcp-grafana at `url`

local M = { languages = { languages.logql }, transport = "mcp" }

-- Loki needs a stream selector, so an empty query reads every stream with a job label.
local ALL_STREAMS = '{job=~".+"}'
local PARSERS = { "json", "logfmt", "pattern", "regexp", "unpack" }

---@param ms integer
---@return string
local function ns(ms)
	return string.format("%d000000", ms)
end

---Nanosecond timestamps don't fit in a Lua number, so this adds 1 to the string.
---@param ts string
---@return string
local function increment(ts)
	local i = #ts
	while ts:sub(i, i) == "9" do
		i = i - 1
	end

	return ts:sub(1, i - 1) .. string.char(ts:byte(i) + 1) .. string.rep("0", #ts - i)
end

---@param field string
---@return string
local function label(field)
	return (field:gsub("[^%w_]", "_"))
end

---@param query string
---@return boolean
local function parses(query)
	for _, name in ipairs(PARSERS) do
		if query:find("|%s*" .. name .. "%f[^%w_]") then
			return true
		end
	end

	return false
end

---@param req LensRequest
---@param known { name: string }[]
---@return string|nil
local function unlabeled(req, known)
	local labels = {}
	for _, f in ipairs(known) do
		labels[f.name] = true
	end

	for _, f in ipairs(req.filters) do
		if not labels[label(f.field)] then
			return f.field .. " isn't a Loki label, add | json or | logfmt to filter on it"
		end
	end
end

---@param req LensRequest
---@return string
local function build(req)
	local q = vim.trim(req.query)
	if q == "" then
		q = ALL_STREAMS
	end

	for _, f in ipairs(req.filters) do
		local name = label(f.field)
		if f.value == nil then
			q = q .. string.format(' | %s %s ""', name, f.negate and "=" or "!=")
		else
			q = q .. string.format(" | %s %s %s", name, f.negate and "!=" or "=", util.quote(record.tostring(f.value)))
		end
	end

	return q
end

---@param labels table<string, string>
---@return LensFilter[]
local function stream_filters(labels)
	local names = vim.tbl_keys(labels)
	table.sort(names)
	return vim.tbl_map(function(name)
		return { field = name, value = labels[name] }
	end, names)
end

---@param nanos string|integer
---@return string
local function rfc3339(nanos)
	nanos = tostring(nanos)
	return os.date("!%Y-%m-%dT%H:%M:%S.", tonumber(nanos:sub(1, -10))) .. nanos:sub(-9) .. "Z"
end

---@param source LensLokiSource
---@param path string
---@param params table<string, string|integer>
---@param on_done fun(err: string|nil, data: table|nil)
---@return fun() cancel
local function get_mcp(source, path, params, on_done)
	local args = {
		datasourceUid = source.transport.datasource,
		startRfc3339 = rfc3339(params.start),
		endRfc3339 = rfc3339(params["end"]),
	}
	local tool = "list_loki_label_names"
	if path == "/loki/api/v1/query_range" then
		tool = "query_loki_logs"
		args.logql = params.query
		args.limit = params.limit
		args.direction = params.direction
		args.format = "loki" -- the query_range response, as Loki sends it
		args.stepSeconds = params.step
	end

	return mcp.call(source, tool, args, function(err, result)
		if not result then
			return on_done(err)
		end

		local data, jerr = http.json(mcp.text(result))
		-- Label names come as a plain list.
		if data and tool == "list_loki_label_names" then
			data = { data = data }
		end
		on_done(jerr, data)
	end)
end

---@param source LensLokiSource
---@param path string
---@param params table<string, string|integer>
---@param on_done fun(err: string|nil, data: table|nil)
---@return fun()|nil cancel
local function get(source, path, params, on_done)
	if source.transport and source.transport.type == "mcp" then
		return get_mcp(source, path, params, on_done)
	end

	return client.fetch(source, path, {
		query = params,
		headers = {
			["X-Scope-OrgID"] = source.org_id,
			-- Keeps the stream labels apart from metadata like detected_level.
			["X-Loki-Response-Encoding-Flags"] = "categorize-labels",
		},
	}, function(err, res)
		if not res then
			return on_done(err)
		elseif res.status >= 400 then
			return on_done(http.error(res))
		end

		local data, jerr = http.json(res.body)
		on_done(jerr, data)
	end)
end

---@param result { result: table[], encodingFlags?: string[] }
---@return LensRecord[]
local function to_records(result)
	-- Without categorized labels, a stream's labels include its metadata.
	local categorized = vim.tbl_contains(result.encodingFlags or {}, "categorize-labels")
	local records = {}
	for _, stream in ipairs(result.result) do
		local filters = categorized and stream_filters(stream.stream) or nil
		for _, value in ipairs(stream.values) do
			local ts, line, labels = value[1], value[2], value[3] or {}
			local rec = parse.line(line)
			rec.fields =
				vim.tbl_extend("keep", rec.fields, stream.stream, labels.structuredMetadata or {}, labels.parsed or {})
			rec.time = tonumber(ts:sub(1, -7)) -- nanoseconds to milliseconds
			rec.raw = { stream = stream.stream, ts = ts, line = line }
			rec.stream = filters
			records[#records + 1] = rec
		end
	end
	return records
end

---@param req LensRequest
---@return integer from
---@return integer to
local function bounds(req)
	local to = req.range.to or time.now()
	-- Like Loki itself, read the hour before the end when there is no start.
	return req.range.from or (to - 3600000), to
end

---@param source LensLokiSource
---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
---@return fun()|nil cancel
function M.search(source, req, on_done)
	local from, to = bounds(req)
	local desc = req.sort ~= "asc"
	local params = {
		query = build(req),
		limit = req.size,
		direction = desc and "backward" or "forward",
		start = ns(from),
		["end"] = ns(to),
	}

	-- The cursor is where the last page ended. `end` excludes it, but `start` includes it, so forward pages start one past it.
	if req.cursor then
		params[desc and "end" or "start"] = req.cursor
	end

	---@param warning string|nil
	local function run(warning)
		return get(source, "/loki/api/v1/query_range", params, function(err, data)
			if not data then
				return on_done(err)
			end

			local result = data.data
			if result.resultType ~= "streams" then
				return on_done("Lens shows log queries only; this LogQL returns " .. result.resultType)
			end

			local records = to_records(result)

			-- Lines of one burst share a millisecond, so sort by the nanosecond strings.
			-- They all have 19 digits, so string order is time order.
			table.sort(records, function(a, b)
				if desc then
					return a.raw.ts > b.raw.ts
				end

				return a.raw.ts < b.raw.ts
			end)

			local edge = records[#records]
			-- mcp-grafana drops the oldest lines past its byte budget, so a short page can have more.
			local more = #records >= req.size or (data.metadata or {}).resultsTruncated
			on_done(nil, {
				records = transformers.run(records, source.transform, source),
				next = more and (desc and edge.raw.ts or increment(edge.raw.ts)) or nil,
				warning = warning,
			})
		end)
	end

	-- Loki filters only see labels, plus the fields a parser like | json adds.
	if #req.filters == 0 or parses(req.query) then
		return run(nil)
	end

	return M.fields(source, req, function(_, known)
		run(unlabeled(req, known))
	end)
end

---@param source LensLokiSource
---@param req LensRequest
---@param step integer
---@param on_done fun(err: string|nil, buckets: LensBucket[]|nil)
---@return fun()|nil cancel
function M.histogram(source, req, step, on_done)
	local from, to = bounds(req)
	local seconds = math.floor(step / 1000)
	local params = {
		query = string.format("sum(count_over_time(%s [%ds]))", build(req), seconds),
		start = ns(from),
		["end"] = ns(to),
		step = seconds,
	}

	return get(source, "/loki/api/v1/query_range", params, function(err, data)
		if not data then
			return on_done(err)
		end

		local buckets = {}
		for _, series in ipairs(data.data.result) do
			for _, point in ipairs(series.values) do
				-- A point counts the logs of the step before it.
				buckets[#buckets + 1] = { time = math.floor(point[1] * 1000) - step, count = tonumber(point[2]) }
			end
		end
		on_done(nil, buckets)
	end)
end

---@param source LensLokiSource
---@param req LensRequest
---@param on_done fun(err: string|nil, fields: { name: string, type?: string }[]|nil)
---@return fun()|nil cancel
function M.fields(source, req, on_done)
	local from, to = bounds(req)

	return get(source, "/loki/api/v1/labels", { start = ns(from), ["end"] = ns(to) }, function(_, data)
		-- Without the labels, the records still give their own fields.
		local known = {}
		for _, name in ipairs(data and data.data or {}) do
			known[#known + 1] = { name = name }
		end

		on_done(nil, known)
	end)
end

return M
