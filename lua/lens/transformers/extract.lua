-- Parses a field that holds a log line, and adds the fields it finds.
--
-- Usage:
--   { "extract", field = "message" }
--
-- Examples:
--   message = '{"level":"error","http":{"status":503}}'   adds level, http.status
--   _msg = 'level=warn msg="disk full"'                   adds level, msg

local parse = require("lens.core.logs.parse")

---@type LensTransformer
local function extract(rec, opts)
	local value = rec.fields[opts.field]
	if type(value) == "string" then
		for key, v in pairs(parse.fields(value)) do
			rec.fields[key] = v
		end
	end
	return rec
end

return extract
