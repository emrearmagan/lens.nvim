local M = {}

---Same start, or contains it once 3 letters are typed. Case doesn't matter.
---@param item string
---@param typed string
---@return boolean
function M.matches(item, typed)
	if typed == "" then
		return true
	end

	local lower, t = item:lower(), typed:lower()
	return lower:sub(1, #t) == t or (#t > 2 and lower:find(t, 1, true) ~= nil)
end

return M
