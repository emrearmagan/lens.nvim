-- Reads a plain text line: the leading timestamp, the level and key=value pairs.
--
-- Examples:
--   2026-01-02T10:00:00Z ERROR failed user=42              time, level, user
--   [2026-01-02 10:00:00] [warn] disk almost full          time, level
--   2026-01-02 10:00:00.123 [main] INFO App - started      time, level

local time = require("lens.core.logs.time")

-- Ways people write a level, and the level they mean.
local LEVEL_WORDS = {
	trace = "trace",
	trc = "trace",
	verbose = "trace",
	finest = "trace",
	finer = "trace",
	debug = "debug",
	dbg = "debug",
	debu = "debug",
	fine = "debug",
	info = "info",
	inf = "info",
	information = "info",
	informational = "info",
	notice = "info",
	warn = "warn",
	warning = "warn",
	wrn = "warn",
	error = "error",
	err = "error",
	eror = "error",
	erro = "error",
	severe = "error",
	fatal = "fatal",
	ftl = "fatal",
	crit = "fatal",
	critical = "fatal",
	alert = "fatal",
	emerg = "fatal",
	emergency = "fatal",
	panic = "fatal",
	dpanic = "fatal",
}

---What the first level word in the first few words means, like "warn" for "WRN" or "[warning]".
---It has to be uppercase or in brackets, so "error" in a message doesn't count.
---@param s string
---@return string|nil
local function level(s)
	for open, word, close in s:sub(1, 48):gmatch("([%[<(]?)%f[%a](%a+)%f[%A]([%]>)]?)") do
		local bracketed = open ~= "" and close ~= ""
		if bracketed or word == word:upper() then
			local name = LEVEL_WORDS[word:lower()]
			if name then
				return name
			end
		end
	end
end

---@param line string
---@return LensFields
return function(line)
	local fields = {}
	local s = line:match("^%s*(.*)$")
	local bracket = s:sub(1, 1) == "["
	local ms, stop = time.parse_at(s, bracket and 2 or 1)
	if ms then
		fields.time = s:sub(bracket and 2 or 1, stop - 1)
		s = s:sub(stop)
	end
	fields.level = level(s)

	-- key=value pairs, quoted ones first.
	for key, value in (" " .. s):gmatch('%s([%a_][%w_%.]*)=("[^"]*"?)') do
		fields[key] = fields[key] or value:gsub('^"', ""):gsub('"$', "")
	end
	for key, value in (" " .. s):gmatch('%s([%a_][%w_%.]*)=([^%s"]+)') do
		fields[key] = fields[key] or value
	end
	return fields
end
