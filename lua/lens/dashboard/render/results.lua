local icons = require("lens.ui.icons")
local time = require("lens.core.logs.time")
local util = require("lens.ui.util")

local M = {}

---@param view LensView
---@param width integer
---@return string
---@return LensHighlight[]
local function query_line(view, width)
	local right = view.language.label .. "  " .. time.label(view.range) .. " "
	local prefix = " " .. icons.prompt .. " "
	local room = width - util.width(right)
	local empty = view.query == ""
	local query = empty and "Search" or util.oneline(view.query)
	local body = util.truncate(query, room - util.width(prefix) - 2)
	local line = util.pad(prefix .. body, room) .. right

	local hls = {
		{ line = 1, col = 1, end_col = 1 + #icons.prompt, group = "LensMuted" },
		{ line = 1, col = #line - #right, end_col = #line, group = "LensMuted" },
	}
	if empty then
		hls[#hls + 1] = { line = 1, col = #prefix, end_col = #prefix + #body, group = "LensMuted" }
	end

	return line, hls
end

---@param view LensView
---@param width integer
---@return { lines: string[], hls: LensHighlight[] }
function M.render(view, width)
	local query, hls = query_line(view, width)

	return { lines = { "", query }, hls = hls }
end

return M
