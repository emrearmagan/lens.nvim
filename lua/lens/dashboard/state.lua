---@class LensState
---@field tabpage integer|nil
---@field win integer|nil
---@field buf integer|nil
---@field source LensSource|nil
---@field view LensViewConfig|nil
---@field result LensResult|string|nil
---@field search_id integer
local M = {
	search_id = 0,
}

function M.reset()
	M.tabpage, M.win, M.buf, M.source, M.view = nil, nil, nil, nil, nil
end

return M
