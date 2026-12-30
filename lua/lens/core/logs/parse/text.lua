-- Reads a plain text line: the leading timestamp, the level and key=value pairs.
--
-- Examples:
--   2026-01-02T10:00:00Z ERROR failed user=42       time, level, user
--   [2026-01-02 10:00:00] [warn] disk almost full   time, level
--   E1228 15:51:44.123456  1 server.go:42] failed   time, level, caller
--   INFO:root:Starting server                       level

local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")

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

---@param line string
---@return LensFields
return function(line)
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
