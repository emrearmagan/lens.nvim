---@class LensState
---@field tabpage integer|nil
---@field win integer|nil
---@field buf integer|nil
---@field source LensSource|nil
---@field view LensViewConfig|nil
---@field result LensResult|string|nil
---@field request LensRequest|nil
---@field page integer
---@field cursors table<integer, any>
---@field search_id integer
---@field first integer|nil
---@field following boolean
---@field stream fun()|nil
local M = {
	page = 1,
	cursors = {},
	search_id = 0,
	following = false,
}

function M.reset()
	M.tabpage = nil
	M.win = nil
	M.buf = nil
	M.source = nil
	M.view = nil
	M.following = false
	M.stream = nil
end

return M
