-- Turns raw log lines into records.
--
-- Usage:
--   parse.line(line, opts)     one line into a record
--   parse.lines(lines, opts)   many lines, a multi-line log like a stack trace stays one record
--
-- opts:
--   timestamps   the source put a timestamp in front of every line, like `docker logs -t`.
--                It becomes the record time.

local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")

local M = {}

-- Tried in order, the first one that reads the line wins.
-- NOTE: keep text last. It reads any line, so anything after it never runs.
local FORMATS = { "json", "logfmt", "text" }

---Removes terminal colors.
---@param s string
---@return string
local function strip_ansi(s)
	s = s:gsub("\27%[[%d;?]*[ -/]*[@-~]", ""):gsub("\27%][^\7]*\7", "")
	return s
end

---Reads the fields in whatever format the line is, and says which one it was.
---JSON fields are still nested.
---@param line string
local function parse_fields(line)
	for _, kind in ipairs(FORMATS) do
		local fields = require("lens.core.logs.parse." .. kind)(line)
		if fields then
			return fields, kind
		end
	end
end

---Does this line continue the log before it, like "    at foo()" or "Caused by: ..."?
---@param line string
---@return boolean
local function continues(line)
	return line:match("^%s+%S") ~= nil
		or line:match("^at%s") ~= nil
		or line:match("^Caused by:") ~= nil
		or line:match("^%.%.%.%s*%d+ more") ~= nil
end

---Parses one line into a record.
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
	local fields, kind = parse_fields(line)
	fields = record.flatten(fields)
	-- Plain text gets the whole line as message.
	if kind == "text" then
		fields.message = fields.message or line
	end
	return { time = stamp, fields = fields, raw = line }, kind
end

---Parses many lines. Lines that continue a log, like a stack trace, join it.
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
				and continues(rec.raw)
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
