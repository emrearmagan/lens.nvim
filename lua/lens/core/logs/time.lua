-- Parses and formats times, and turns ranges like "15m" into from and to.
-- Times are always Unix time in ms.
--
-- Usage:
--   time.now()               the time right now
--   time.parse(value)        ISO, Unix time in any unit, syslog or Apache time
--   time.parse_at(s, init)   a timestamp that starts at init in a line
--   time.resolve(spec)       a range like "15m" to { from, to, label }
--   time.format(ms, fmt)     local time with strftime, plus %L for ms
--   time.iso(ms)             UTC, like 2026-01-02T10:00:00.000Z
--   time.ago(ms)             how long ago, like "2h ago"
--
-- Ranges:
--   "15m", "7d", "all"
--   "now-2h..now-1h"
--   "2026-01-01T10:00..2026-01-01T12:00"

local M = {}

local MONTHS = {
	jan = 1,
	feb = 2,
	mar = 3,
	apr = 4,
	may = 5,
	jun = 6,
	jul = 7,
	aug = 8,
	sep = 9,
	oct = 10,
	nov = 11,
	dec = 12,
}

local UNITS = { s = 1000, m = 60000, h = 3600000, d = 86400000, w = 604800000 }

---Turns a UTC date into Unix seconds, ignoring the system timezone.
---The day math is from https://howardhinnant.github.io/date_algorithms.html#days_from_civil
local function utc(y, m, d, hh, mm, ss)
	y = m <= 2 and y - 1 or y
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local days = era * 146097 + doe - 719468
	return days * 86400 + hh * 3600 + mm * 60 + ss
end

---Reads a zone like "Z", "+01:00" or " +0100" at `pos`.
---@param s string
---@param pos integer
---@return integer|nil offset_seconds nil when there's no zone
---@return integer next position
local function zone_at(s, pos)
	if s:sub(pos, pos) == "Z" or s:sub(pos, pos) == "z" then
		return 0, pos + 1
	end
	local sign, hh, mm, stop = s:match("^%s?([+-])(%d%d):?(%d%d)()", pos)
	if sign then
		local offset = tonumber(hh) * 3600 + tonumber(mm) * 60
		return sign == "+" and offset or -offset, stop
	end
	return nil, pos
end

---Builds the time from the matched parts, plus the fraction and zone that follow at `pos`.
---@return integer ms
---@return integer stop
local function finish(s, pos, y, m, d, hh, mm, ss)
	y, m, d, hh, mm, ss = tonumber(y), tonumber(m), tonumber(d), tonumber(hh), tonumber(mm), tonumber(ss)
	local frac, after = s:match("^[.,](%d+)()", pos)
	local offset, stop = zone_at(s, after or pos)
	-- No zone means local time.
	local seconds = offset and utc(y, m, d, hh, mm, ss) - offset
		or os.time({ year = y, month = m, day = d, hour = hh, min = mm, sec = ss })
	local ms = frac and tonumber((frac .. "00"):sub(1, 3)) or 0
	return seconds * 1000 + ms, stop
end

---Unix time in seconds, ms, µs or ns to ms. Guesses the unit from how big the number is.
---@param n number
---@return integer
local function from_number(n)
	local a = math.abs(n)
	if a >= 1e17 then
		return math.floor(n / 1e6)
	elseif a >= 1e14 then
		return math.floor(n / 1e3)
	elseif a >= 1e11 then
		return math.floor(n)
	end
	return math.floor(n * 1000)
end

---"15m", "1h" or "7d" in ms.
---@param s string
---@return integer|nil
local function duration(s)
	local n, unit = s:match("^(%d+)%s*([smhdw])$")
	if not n then
		return nil
	end
	return tonumber(n) * UNITS[unit]
end

---One side of "a..b": empty, "now", "now-2h" or a timestamp. false when it's none of those.
---@param s string
---@param now integer
---@return integer|nil|false
local function point(s, now)
	s = vim.trim(s)
	if s == "" then
		return nil
	elseif s == "now" then
		return now
	end
	local back = duration(s:match("^now%-(.+)$") or "")
	if back then
		return now - back
	end
	return M.parse(s) or false
end

---@return integer
function M.now()
	local sec, usec = vim.uv.gettimeofday()
	return sec * 1000 + math.floor(usec / 1000)
end

---@param ms integer
---@param now? integer
---@return string
function M.ago(ms, now)
	local seconds = ((now or M.now()) - ms) / 1000
	if seconds < 60 then
		return "just now"
	elseif seconds < 3600 then
		return math.floor(seconds / 60) .. "m ago"
	elseif seconds < 86400 then
		return math.floor(seconds / 3600) .. "h ago"
	end

	return math.floor(seconds / 86400) .. "d ago"
end

---Reads a timestamp that starts at `init`. Times without a zone are local time.
---@param s string
---@param init? integer
---@return integer|nil ms
---@return integer|nil stop index after the timestamp
function M.parse_at(s, init)
	init = init or 1
	-- 2026-12-28T15:51:44.123Z, 2026-12-28 15:51:44,123 +01:00, 2026/12/28 15:51:44, 2026-12-28T15:51
	local y, mon, d, hh, mi, pos = s:match("^(%d%d%d%d)[-/](%d%d)[-/](%d%d)[T ](%d%d):(%d%d)()", init)
	if y then
		local ss, after = s:match("^:(%d%d)()", pos)
		return finish(s, after or pos, y, mon, d, hh, mi, ss or 0)
	end
	local ss
	-- 28/Dec/2026:15:51:44 +0100 (Apache)
	d, mon, y, hh, mi, ss, pos = s:match("^(%d%d)/(%a%a%a)/(%d%d%d%d):(%d%d):(%d%d):(%d%d)()", init)
	if d and MONTHS[mon:lower()] then
		return finish(s, pos, y, MONTHS[mon:lower()], d, hh, mi, ss)
	end
	-- Dec 28 15:51:44 (syslog, this year)
	mon, d, hh, mi, ss, pos = s:match("^(%a%a%a) +(%d%d?) (%d%d):(%d%d):(%d%d)()", init)
	if mon and MONTHS[mon:lower()] then
		return finish(s, pos, os.date("%Y"), MONTHS[mon:lower()], d, hh, mi, ss)
	end
	-- 15:51:44.123 (today)
	hh, mi, ss, pos = s:match("^(%d%d):(%d%d):(%d%d)()", init)
	if hh then
		local today = os.date("*t")
		return finish(s, pos, today.year, today.month, today.day, hh, mi, ss)
	end
	return nil, nil
end

---Reads a time from a field value: a number, a numeric string, "now" or a timestamp.
---@param value any
---@return integer|nil ms
function M.parse(value)
	if type(value) == "number" then
		return from_number(value)
	end
	if type(value) ~= "string" or value == "" then
		return nil
	end
	if value:match("^%d+%.?%d*$") and #value >= 9 then
		return from_number(tonumber(value))
	end
	if value == "now" then
		return M.now()
	end
	return (M.parse_at(vim.trim(value), 1))
end

---Turns a range like "15m" into from and to.
---@param spec string "15m", "all", "now-2h..now-1h" or "<time>..<time>"
---@param now? integer
---@return LensRange|nil range
---@return string|nil err
function M.resolve(spec, now)
	now = now or M.now()
	if spec == "all" then
		return {}
	end
	local dur = duration(spec)
	if dur then
		return { from = now - dur, to = now }
	end
	local left, right = spec:match("^(.-)%.%.(.*)$")
	if left then
		local from, to = point(left, now), point(right, now)
		if from ~= false and to ~= false then
			return { from = from, to = to }
		end
	end
	return nil, "invalid time range: " .. spec
end

---Formats in local time. `%L` becomes the milliseconds.
---@param ms integer
---@param fmt? string
---@return string
function M.format(ms, fmt)
	fmt = fmt or "%Y-%m-%d %H:%M:%S.%L"
	local sec = math.floor(ms / 1000)
	fmt = fmt:gsub("%%L", string.format("%03d", ms % 1000))
	return os.date(fmt, sec) --[[@as string]]
end

---UTC in ISO format, like 2026-01-02T10:00:00.000Z.
---@param ms integer
---@return string
function M.iso(ms)
	local sec = math.floor(ms / 1000)
	return os.date("!%Y-%m-%dT%H:%M:%S", sec) .. string.format(".%03dZ", ms % 1000)
end

return M
