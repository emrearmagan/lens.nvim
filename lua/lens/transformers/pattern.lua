-- Takes fields out of a text field with a Lua pattern, one field per capture.
--
-- Usage:
--   { "pattern", field = "message", pattern = "^(%u+) (%S+)", into = { "method", "path" } }

---@type LensTransformer
local function pattern(rec, opts)
	local value = rec.fields[opts.field]
	if type(value) == "string" then
		local captures = { value:match(opts.pattern) }
		for i, name in ipairs(opts.into) do
			rec.fields[name] = captures[i] or rec.fields[name]
		end
	end
	return rec
end

return pattern
