-- Parses the field that holds the log line, and adds the fields it finds.
-- It takes the first message field a record has, like message, msg or _msg.
--
-- Usage:
--   { "extract" }                  parses the message field
--   { "extract", field = "log" }   parses `log`
--
-- Examples:
--   message = '{"level":"error","http":{"status":503}}'   adds level, http.status
--   _msg = 'level=warn msg="disk full"'                   adds level, msg

local parse = require("lens.core.logs.parse")

-- Fields that usually hold the log line. The first one with a string gets parsed.
local FIELDS = { "message", "msg", "_msg", "log", "line" }

---@type LensTransformer
local function extract(records, opts)
	local names = opts.field and { opts.field } or FIELDS
	for _, rec in ipairs(records) do
		for _, name in ipairs(names) do
			local value = rec.fields[name]
			if type(value) == "string" then
				local parsed, kind = parse.line(value)
				-- Text gives the whole value back as message, and we have that already.
				if kind == "text" then
					parsed.fields.message = nil
				end
				for key, v in pairs(parsed.fields) do
					rec.fields[key] = v
				end
				break
			end
		end
	end
	return records
end

return extract
