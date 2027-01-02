local bar = require("lens.ui.statusline")
local config = require("lens.config")
local controller = require("lens.dashboard.controller")
local icons = require("lens.ui.icons")
local state = require("lens.dashboard.state")
local time = require("lens.core.logs.time")
local util = require("lens.ui.util")

local M = {}

---@param result LensResult
---@return string
local function count(result)
	local shown = #result.records
	if state.page == 1 and not result.next then
		return util.number(shown)
	end

	local first = (state.page - 1) * config.options.page_size + 1
	local text = util.number(first) .. "-" .. util.number(first + shown - 1)
	return result.total and (text .. " of " .. util.number(result.total)) or text
end

---@param source LensSource
---@return LensSegment[]
local function views(source)
	local out = {}
	for _, view in ipairs(source.views) do
		local active = view == state.view
		local label = (view.key and (view.key .. " ") or "") .. view.name .. (active and "*" or "")
		out[#out + 1] = {
			text = label,
			group = active and "LensFooterActive" or nil,
			short = not active and view.key or nil,
		}
	end

	if not state.view.name then
		out[#out + 1] = { text = "Search*", group = "LensFooterActive" }
	end

	return out
end

---@return LensSegment[] left
---@return LensSegment[] right
local function render()
	local source = state.source
	if not source then
		return {}, {}
	end

	local right = {}
	local bars = controller.bars()
	if bars then
		local fmt = "%b %d %H:%M:%S"
		local logs = util.number(bars.count) .. (bars.count == 1 and " log" or " logs")
		local range = time.format(bars.from, fmt) .. " to " .. time.format(bars.to, fmt) .. ", " .. logs
		right[#right + 1] = { text = range, group = "LensFooter", short = "" }
	end
	if state.following then
		right[#right + 1] = controller.at_newest() and { text = icons.dot .. " Live", group = "LensFooterSuccess" }
			or { text = icons.dot .. " Paused", group = "LensFooterWarn" }
	end
	local result = state.result
	if type(result) == "table" then
		if result.warning then
			right[#right + 1] = { text = result.warning, group = "LensFooterWarn", short = "" }
		end
		if #result.records > 0 then
			right[#right + 1] = { text = count(result), group = "LensFooter", short = "" }
		end
	end

	right[#right + 1] = bar.help()
	return views(source), right
end

local statusline = bar.new({
	render = render,
	busy = function()
		return state.source ~= nil and (state.result == nil or state.histogram == nil)
	end,
	on_tick = function()
		require("lens.dashboard").render()
	end,
})

---@param win integer
function M.attach(win)
	statusline:attach(win)
end

function M.refresh()
	statusline:refresh()
end

return M
