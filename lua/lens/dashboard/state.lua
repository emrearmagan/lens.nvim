---@class LensState
---@field tabpage integer|nil
---@field win integer|nil
---@field buf integer|nil
---@field view LensView|nil
local M = {
	tabpage = nil,
	win = nil,
	buf = nil,
	view = nil,
}

function M.reset()
	M.tabpage, M.win, M.buf, M.view = nil, nil, nil, nil
end

return M
