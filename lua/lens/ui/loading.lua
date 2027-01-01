local M = {}

local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

---@param height number From 0 to 1
---@return string
local function bar(height)
	return BARS[math.floor(height * 7) + 1]
end

---@param width integer
---@return string
function M.scan(width)
	local at = vim.uv.now() / 12 % (width + 20) - 10
	local chars = {}
	for i = 1, width do
		local height = 1 - math.abs(i - at) / 10
		chars[i] = height > 0 and bar(height) or " "
	end
	return table.concat(chars)
end

---@param count integer
---@return string
function M.bounce(count)
	local chars = {}
	for i = 1, count do
		chars[i] = bar((math.sin(vim.uv.now() / 120 - i * 0.9) + 1) / 2)
	end
	return table.concat(chars)
end

return M
