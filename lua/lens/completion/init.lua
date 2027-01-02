local M = {}

---@param item string
---@param typed string
---@return boolean
function M.matches(item, typed)
	item, typed = item:lower(), typed:lower()
	return vim.startswith(item, typed) or (#typed > 2 and item:find(typed, 1, true) ~= nil)
end

return M
