-- Turns raw log lines into fields.
--
-- Usage:
--   parse.line(line, opts)     one line into a record
--   parse.lines(lines, opts)   many lines, a multi-line log like a stack trace stays one record
--
-- opts:
--   timestamps   lines start with a `docker logs -t` timestamp, it becomes the record time
--
-- Examples:
--   {"level":"warn","http":{"status":503}}      level, http.status
--   time=... level=error msg="db down"          time, level, msg
--   2026-01-02T10:00:00Z ERROR failed user=42   time, level, user, message

local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")

local M = {}

---Removes terminal colors.
---@param s string
---@return string
local function strip_ansi(s)
	s = s:gsub("\27%[[%d;?]*[ -/]*[@-~]", ""):gsub("\27%][^\7]*\7", "")
	return s
end

---Decodes a JSON object, nil for anything else.
---@param s string
---@return table<string, any>|nil fields Still nested
local function json_fields(s)
	local ok, value = pcall(vim.json.decode, s, { luanil = { object = true } })
	if ok and type(value) == "table" and next(value) ~= nil and not vim.islist(value) then
		return value
	end
end

---Reads a quoted value, with \" and \n escapes.
---@param s string
---@param pos integer position after the opening quote
---@return string|nil value
---@return integer pos after the closing quote
local function quoted(s, pos)
	local out = {}
	while pos <= #s do
		local c = s:sub(pos, pos)
		if c == "\\" then
			local n = s:sub(pos + 1, pos + 1)
			out[#out + 1] = n == "n" and "\n" or n == "t" and "\t" or n
			pos = pos + 2
		elseif c == '"' then
			return table.concat(out), pos + 1
		else
			out[#out + 1] = c
			pos = pos + 1
		end
	end
	return nil, pos
end

---Reads logfmt. The line has to start with key=value and have at least two pairs.
---@param s string
---@return LensFields|nil
local function logfmt_fields(s)
	local out, pairs_found, pos = {}, 0, 1
	while true do
		pos = s:find("%S", pos)
		if not pos then
			break
		end
		local key, after = s:match("^([%w_%.%-@/]+)=()", pos)
		if not key then
			if pairs_found == 0 then
				return nil
			end
			-- A word without a value is a flag.
			local word, next_pos = s:match("^([%w_%.%-@/]+)()", pos)
			if not word then
				return nil
			end
			out[word] = true
			pos = next_pos
		else
			local value
			if s:sub(after, after) == '"' then
				value, pos = quoted(s, after + 1)
				if value == nil then
					return nil
				end
			else
				value, pos = s:match("^(%S*)()", after)
			end
			out[key] = value
			pairs_found = pairs_found + 1
		end
	end
	return pairs_found >= 2 and out or nil
end

---Finds a level word at the start, like "INFO", "[warn]" or "<error>".
---It has to be uppercase or in brackets.
---@param s string
---@return string|nil word
---@return string rest
local function leading_level(s)
	local open, word, close, rest = s:match("^([%[%(<]?)(%a+)([%]%)>]?):?%s+(.*)$")
	if not word then
		open, word, close = s:match("^([%[%(<]?)(%a+)([%]%)>]?):?$")
		rest = ""
	end
	if word then
		local bracketed = open ~= "" and close ~= ""
		if record.LEVEL_WORDS[word:lower()] and (bracketed or word == word:upper()) and #word >= 3 then
			return word, rest
		end
	end
	return nil, s
end

---Pulls fields out of a plain text line: the timestamp, the level and key=value pairs.
---@param line string
---@return LensFields
local function text_fields(line)
	local fields = {}
	local s = line:match("^%s*(.*)$")
	local rest = s

	-- klog/glog: I1228 15:51:44.123456   123 file.go:42] message
	local klevel, kmo, kd, krest = s:match("^([IWEF])(%d%d)(%d%d) (.*)$")
	if klevel then
		local ms, stop = time.parse_at(krest, 1)
		if ms then
			fields.time = string.format("%s-%s-%sT%s", os.date("%Y"), kmo, kd, krest:sub(1, stop - 1))
			fields.level = klevel
			fields.caller = krest:sub(stop):match("^%s*%d*%s*([%w_%.%-]+:%d+)%]")
			return fields
		end
	end

	local bracket = s:sub(1, 1) == "["
	local ms, stop = time.parse_at(s, bracket and 2 or 1)
	if ms then
		fields.time = s:sub(bracket and 2 or 1, stop - 1)
		rest = s:sub(stop)
		if bracket then
			rest = rest:gsub("^%]", "")
		end
		rest = rest:match("^[%s|%-]*(.*)$")
	end

	local word
	word, rest = leading_level(rest)
	if not word then
		-- Python logging and the like: "INFO:root:message", or a level in the first few words.
		local w, r = rest:match("^(%u+):([%w_%.]*:.*)$")
		if w and record.LEVEL_WORDS[w:lower()] then
			word, rest = w, r
		else
			local head = rest:sub(1, 48)
			for candidate in head:gmatch("%f[%a](%u%u%u+)%f[%A]") do
				if record.LEVEL_WORDS[candidate:lower()] and #candidate >= 4 then
					word = candidate
					break
				end
			end
			-- Go style: "cleanup.go:165:Cleanup() [I] message"
			word = word or rest:sub(1, 120):match("%s%[([TDIWEF])%]%s")
		end
	end
	if word then
		fields.level = word
	end

	-- key=value pairs, quoted ones first.
	for key, value in (" " .. rest):gmatch('%s([%a_][%w_%.]*)=("[^"]*"?)') do
		fields[key] = fields[key] or value:gsub('^"', ""):gsub('"$', "")
	end
	for key, value in (" " .. rest):gmatch('%s([%a_][%w_%.]*)=([^%s"]+)') do
		fields[key] = fields[key] or value
	end
	return fields
end

---Reads the fields in whatever format the line is, and says which one it was.
---@param line string
---@return table<string, any> fields Still nested for JSON
---@return "json"|"logfmt"|"text" kind
local function parse_fields(line)
	local first = line:find("{", 1, true)
	if first and line:find("}%s*$") then
		local fields = json_fields(line:sub(first))
		if fields then
			if first > 1 then
				-- "2026-12-28T10:00:00Z api | {json}": take the time and level from the prefix too.
				local prefix = text_fields(line:sub(1, first - 1))
				fields.time = fields.time or prefix.time
				fields.level = fields.level or prefix.level
			end
			return fields, "json"
		end
	end
	local fields = logfmt_fields(line)
	if fields then
		return fields, "logfmt"
	end
	return text_fields(line), "text"
end

---Unwraps docker's json-file lines: {"log": "...", "stream": "stdout", "time": "..."}
---@param fields table<string, any>
---@return table<string, any>
local function unwrap_docker(fields)
	if type(fields.log) == "string" and fields.stream and fields.time and vim.tbl_count(fields) == 3 then
		local log = fields.log:gsub("\n$", "")
		local inner, kind = parse_fields(log)
		if kind == "text" then
			inner.message = inner.message or log
		end
		inner.stream = inner.stream or fields.stream
		inner.time = inner.time or fields.time
		return inner
	end
	return fields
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
	if kind == "json" then
		fields = unwrap_docker(fields)
	end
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
