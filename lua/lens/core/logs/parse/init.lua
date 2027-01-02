-- Turns raw log lines into records.
--
-- Usage:
--   parse.fields(text)         the fields of a log text, in whatever format it is
--   parse.flatten(doc)         nested JSON to dotted keys like http.status
--   parse.line(line, opts)     one line into a record
--   parse.lines(lines, opts)   many lines, a multi-line log like a stack trace stays one record
--
-- opts:
--   timestamps   the source put a timestamp in front of every line, like `docker logs -t`.
--                It becomes the record time. Without it, the time comes from a field like @timestamp.

local plain = require("lens.core.logs.parse.text")
local time = require("lens.core.logs.time")

local M = {}

-- Tried in order, the first one that reads the text wins. Anything else is plain text.
local FORMATS = {
	{ name = "json", read = require("lens.core.logs.parse.json") },
	{ name = "logfmt", read = require("lens.core.logs.parse.logfmt") },
	{ name = "clf", read = require("lens.core.logs.parse.clf") },
}

-- Where common loggers put the time, checked in this order.
local TIME_FIELDS =
	{ "@timestamp", "timestamp", "time", "ts", "_time", "t", "datetime", "date", "asctime", "eventTime" }

---@param s string
---@return string
local function strip_ansi(s)
	s = s:gsub("\27%[[%d;?]*[ -/]*[@-~]", ""):gsub("\27%][^\7]*\7", "")
	return s
end

---@param value table<string, any>
---@param prefix? string
---@param out? LensFields
---@return LensFields
function M.flatten(value, prefix, out)
	out = out or {}
	for k, v in pairs(value) do
		local key = prefix and (prefix .. "." .. tostring(k)) or tostring(k)
		if type(v) == "table" and next(v) ~= nil and not vim.islist(v) then
			M.flatten(v, key, out)
		else
			out[key] = v
		end
	end
	return out
end

---Reads the fields in whatever format the text is, and says which one it was.
---@param text string
---@return LensFields
---@return string kind
function M.fields(text)
	for _, format in ipairs(FORMATS) do
		local fields = format.read(text)
		if fields then
			return M.flatten(fields), format.name
		end
	end
	return plain(text), "text"
end

---@param line string
---@param opts? { timestamps?: boolean }
---@return LensRecord
---@return string kind
function M.line(line, opts)
	opts = opts or {}
	line = strip_ansi(line):gsub("\r$", "")
	local stamp
	-- `docker logs -t` puts a timestamp in front.
	if opts.timestamps then
		local prefix, rest = line:match("^(%d%d%d%d%-%d%d%-%d%dT%S+)%s?(.*)$")
		if prefix then
			stamp = time.parse(prefix)
			line = rest
		end
	end
	local fields, kind = M.fields(line)
	-- Text and access logs get the whole line as message.
	if kind == "text" or kind == "clf" then
		fields.message = fields.message or line
	end
	if not stamp then
		for _, key in ipairs(TIME_FIELDS) do
			stamp = time.parse(fields[key])
			if stamp then
				break
			end
		end
	end
	return { time = stamp, fields = fields, raw = line }, kind
end

---Indented lines, like a stack trace, join the log before them.
---@param lines string[]
---@param opts? { timestamps?: boolean }
---@return LensRecord[]
function M.lines(lines, opts)
	opts = opts or {}
	local out = {}
	for _, line in ipairs(lines) do
		if line ~= "" and line ~= "\r" then
			local rec, kind = M.line(line, opts)
			local prev = out[#out]
			if
				prev
				and type(prev.fields.message) == "string"
				and kind == "text"
				and not rec.fields.time
				and not rec.fields.level
				and rec.raw:find("^%s")
			then
				prev.raw = prev.raw .. "\n" .. rec.raw
				prev.fields.message = prev.fields.message .. "\n" .. rec.raw
			else
				out[#out + 1] = rec
			end
		end
	end
	return out
end

return M
