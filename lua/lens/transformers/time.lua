-- Sets the record time from a field.
--
-- Usage:
--   { "time" }                      the first usual time field that parses, like @timestamp or ts
--   { "time", field = "created" }   that field

local time = require("lens.core.logs.time")

-- Where common loggers put the time, checked in this order.
local KEYS = { "@timestamp", "timestamp", "time", "ts", "_time", "t", "datetime", "date", "asctime", "eventTime" }

---@type LensTransformer
local function set_time(rec, opts)
	if rec.time and not opts.field then
		return rec
	end

	for _, key in ipairs(opts.field and { opts.field } or KEYS) do
		local ms = time.parse(rec.fields[key])
		if ms then
			rec.time = ms
			break
		end
	end

	return rec
end

return set_time
