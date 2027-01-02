-- VictoriaLogs, searched with LogsQL.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       victorialogs = {
--         ---@type LensVictoriaLogsSource
--         home = {
--           url = "http://localhost:9428",
--           -- account_id = 0, -- tenant
--           -- project_id = 0,
--           -- transport = { type = "mcp" }, -- url is an MCP server like mcp-victorialogs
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

---@class LensVictoriaLogsSource : LensHttpSource
---@field url string
---@field account_id? string|integer Tenant, sent as AccountID
---@field project_id? string|integer Tenant, sent as ProjectID
---@field transport? LensTransport Search through the `query`, `field_names` and `hits` tools of the MCP server at `url`

local M = { languages = { languages.logsql }, transport = "mcp" }

-- Every log has these, and they take their own syntax: _stream:{app="api"}, _time:2026-01-01T10:00:00Z.
local BUILTIN = { _stream = true, _stream_id = true, _time = true }

-- The MCP server's tools, by the API path they call.
local TOOLS = {
	["/select/logsql/query"] = "query",
	["/select/logsql/field_names"] = "field_names",
	["/select/logsql/hits"] = "hits",
}

---@param name string
---@return string
local function field(name)
	return name:match("^[%w_%.]+$") and name or util.quote(name)
end

---@param f LensFilter
---@return string
local function clause(f)
	local out
	if BUILTIN[f.field] then
		out = f.value == nil and "*" or (f.field .. ":" .. tostring(f.value))
	else
		out = f.value == nil and (field(f.field) .. ":*")
			or (field(f.field) .. ":=" .. util.quote(record.tostring(f.value)))
	end

	return (f.negate and "-" or "") .. out
end

---Split "filters | pipes" at the first pipe outside quotes.
---@param q string
---@return string filters
---@return string pipes
local function split(q)
	local quote
	local i = 1

	while i <= #q do
		local c = q:sub(i, i)
		if quote and c == "\\" then
			i = i + 1
		elseif quote then
			if c == quote then
				quote = nil
			end
		elseif c == '"' or c == "'" or c == "`" then
			quote = c
		elseif c == "|" then
			return vim.trim(q:sub(1, i - 1)), " " .. vim.trim(q:sub(i))
		end
		i = i + 1
	end

	return vim.trim(q), ""
end

---The filters of the query plus the filter pills, and the query's pipes.
---@param req LensRequest
---@return string filters
---@return string pipes
local function where(req)
	local filters, pipes = split(req.query)
	local parts = {}

	if filters ~= "" and filters ~= "*" then
		parts[#parts + 1] = "(" .. filters .. ")"
	end

	for _, f in ipairs(req.filters) do
		parts[#parts + 1] = clause(f)
	end

	if #parts == 0 then
		parts[1] = "*"
	end

	return table.concat(parts, " "), pipes
end

---@param req LensRequest
---@return string
local function build(req)
	local filters, pipes = where(req)
	local q = filters .. pipes

	if not pipes:find("|%s*sort") then
		q = q .. " | sort by (_time)" .. (req.sort == "asc" and "" or " desc")
	end

	if req.cursor then
		q = q .. " | offset " .. req.cursor
	end

	return q .. " | limit " .. req.size
end

---@param source LensVictoriaLogsSource
---@param path string
---@param form table<string, string>
---@param on_done fun(err: string|nil, body: string|nil)
---@return fun()|nil cancel
local function request(source, path, form, on_done)
	if source.transport and source.transport.type == "mcp" then
		local args = vim.tbl_extend("force", form, {
			-- The tools need a start, 0 reads it all.
			start = form.start or "0",
			tenant = (source.account_id or 0) .. ":" .. (source.project_id or 0),
		})
		return mcp.call(source, TOOLS[path], args, function(err, result)
			on_done(err, result and mcp.text(result))
		end)
	end

	return client.fetch(source, path, {
		method = "POST",
		form = form,
		headers = {
			AccountID = source.account_id and tostring(source.account_id) or nil,
			ProjectID = source.project_id and tostring(source.project_id) or nil,
		},
	}, function(err, res)
		if not res then
			return on_done(err)
		elseif res.status >= 400 then
			return on_done(http.error(res))
		end

		on_done(nil, res.body)
	end)
end

---@param req LensRequest
---@return table<string, string>
local function window(req)
	return {
		start = req.range.from and time.iso(req.range.from) or nil,
		["end"] = req.range.to and time.iso(req.range.to) or nil,
	}
end

---@param source LensVictoriaLogsSource
---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
---@return fun()|nil cancel
function M.search(source, req, on_done)
	local form = window(req)
	form.query = build(req)

	return request(source, "/select/logsql/query", form, function(err, body)
		if not body then
			return on_done(err)
		end

		local records = {}
		for line in body:gmatch("[^\n]+") do
			local obj, jerr = http.json(line)
			if not obj then
				return on_done(jerr)
			end

			local fields = parse.flatten(obj)
			records[#records + 1] = {
				time = time.parse(fields._time),
				fields = fields,
				raw = obj,
				stream = fields._stream and { { field = "_stream", value = fields._stream } },
			}
		end

		local offset = req.cursor or 0
		on_done(nil, {
			records = transformers.run(records, source.transform, source),
			next = #records >= req.size and (offset + #records) or nil,
		})
	end)
end

---@param source LensVictoriaLogsSource
---@param req LensRequest
---@param step integer
---@param on_done fun(err: string|nil, buckets: LensBucket[]|nil)
---@return fun()|nil cancel
function M.histogram(source, req, step, on_done)
	local filters, pipes = where(req)
	local form = window(req)
	form.query = filters .. pipes
	form.step = step .. "ms"

	return request(source, "/select/logsql/hits", form, function(err, body)
		if not body then
			return on_done(err)
		end
		local data, jerr = http.json(body)
		if not data then
			return on_done(jerr)
		end

		local buckets = {}
		for _, hits in ipairs(data.hits or {}) do
			for i, ts in ipairs(hits.timestamps) do
				buckets[#buckets + 1] = { time = time.parse(ts), count = hits.values[i] }
			end
		end
		on_done(nil, buckets)
	end)
end

---@param source LensVictoriaLogsSource
---@param req LensRequest
---@param on_done fun(err: string|nil, fields: { name: string, type?: string }[]|nil)
---@return fun()|nil cancel
function M.fields(source, req, on_done)
	local form = window(req)
	-- Only the fields of the logs this search reads, not of every stream.
	form.query = (where(req))

	return request(source, "/select/logsql/field_names", form, function(_, body)
		-- Without the names, the records still give their own fields.
		local data = body and http.json(body)
		local known = {}
		for _, v in ipairs(data and data.values or {}) do
			known[#known + 1] = { name = v.value }
		end

		on_done(nil, known)
	end)
end

return M
