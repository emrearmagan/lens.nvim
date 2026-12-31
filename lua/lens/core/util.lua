local M = {}

---@param fn function
---@return fun()
function M.partial(fn, ...)
	local args = { ... }
	return function()
		fn(unpack(args))
	end
end

---The item `delta` steps from `current`, wrapping around. Without `current`, 1 gives the first item and -1 the last.
---@generic T
---@param list T[]
---@param current any
---@param delta integer
---@return T
function M.cycle(list, current, delta)
	local index = delta > 0 and 0 or #list + 1
	for i, item in ipairs(list) do
		if item == current then
			index = i
		end
	end
	return list[(index - 1 + delta) % #list + 1]
end

---@param options string[]
---@param prefix string
---@return string[]
function M.prefixed(options, prefix)
	return vim.tbl_filter(function(option)
		return vim.startswith(option, prefix)
	end, options)
end

---The last `max` lines of `text`.
---@param text string
---@param max integer
---@return string[]
function M.lines(text, max)
	local lines = vim.split(text, "\n", { plain = true, trimempty = true })
	return vim.list_slice(lines, math.max(1, #lines - max + 1))
end

---@param s string
---@return string
function M.quote(s)
	return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

---Turns text into a pattern that matches it in any case: "err" becomes "[Ee][Rr][Rr]".
---@param s string
---@return string
function M.caseless(s)
	s = s:gsub("%W", "%%%0"):gsub("%a", function(c)
		return "[" .. c:upper() .. c:lower() .. "]"
	end)
	return s
end

return M
