-- Reads a JSON object. The fields stay nested.
--
-- Example:
--   {"level":"warn","http":{"status":503}}     level, http

---@param line string
---@return table<string, any>|nil
return function(line)
	if not line:find("^%s*{") then
		return nil
	end
	local ok, value = pcall(vim.json.decode, line, { luanil = { object = true } })
	if ok and type(value) == "table" and next(value) ~= nil and not vim.islist(value) then
		return value
	end
end
