-- Reads a JSON object, also one after a text prefix.
-- The fields stay nested.
--
-- Examples:
--   {"level":"warn","http":{"status":503}}     level, http
--   2026-12-28T10:00:00Z api | {"msg":"hi"}    time, msg

local text = require("lens.core.logs.parse.text")

---Decodes a JSON object, nil for anything else.
---@param s string
---@return table<string, any>|nil
local function decode(s)
	local ok, value = pcall(vim.json.decode, s, { luanil = { object = true } })
	if ok and type(value) == "table" and next(value) ~= nil and not vim.islist(value) then
		return value
	end
end

---@param line string
---@return table<string, any>|nil
return function(line)
	local first = line:find("{", 1, true)
	if not first or not line:find("}%s*$") then
		return nil
	end
	local fields = decode(line:sub(first))
	if fields and first > 1 then
		-- Take the time and level from the prefix too.
		local prefix = text(line:sub(1, first - 1))
		fields.time = fields.time or prefix.time
		fields.level = fields.level or prefix.level
	end
	return fields
end
