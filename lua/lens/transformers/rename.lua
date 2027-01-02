-- Renames a field.
--
-- Usage:
--   { "rename", from = "msg", to = "message" }

---@type LensTransformer
local function rename(rec, opts)
	local value = rec.fields[opts.from]
	if value ~= nil then
		rec.fields[opts.to], rec.fields[opts.from] = value, nil
	end
	return rec
end

return rename
