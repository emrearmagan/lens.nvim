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
---@field requests LensRequests
---@field anchor { view: LensViewConfig, time: integer, fields: table<string, any> }|nil The log the surrounding view is centered on
---@field histogram LensHistogramBar[]|false|nil nil while loading, false for no bars
---@field histogram_line integer|nil
---@field histogram_requests LensRequests
local M = {
	page = 1,
	cursors = {},
	search_id = 0,
	following = false,
	requests = require("lens.core.requests").new(),
	histogram_requests = require("lens.core.requests").new(),
}

function M.reset()
	M.tabpage = nil
	M.win = nil
	M.buf = nil
	M.source = nil
	M.view = nil
	M.following = false
	M.stream = nil
	M.histogram = false
	M.requests.cancel()
	M.histogram_requests.cancel()
end

return M
