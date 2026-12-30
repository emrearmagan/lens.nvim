-- Sets the record time from a field.
--
-- Usage:
--   { "time" }                      the first usual time field that parses, like @timestamp or ts
--   { "time", field = "created" }   that field

local time = require("lens.core.logs.time")

-- Where common loggers put the time, checked in this order.
local KEYS = { "@timestamp", "timestamp", "time", "ts", "_time", "t", "datetime", "date", "asctime", "eventTime" }

---@type LensTransformer
local function set_time(records, opts)
	local keys = opts.field and { opts.field } or KEYS
	for _, rec in ipairs(records) do
		if opts.field or not rec.time then
			for _, key in ipairs(keys) do
				local ms = time.parse(rec.fields[key])
				if ms then
					rec.time = ms
					break
				end
			end
		end
	end
	return records
end

return set_time
