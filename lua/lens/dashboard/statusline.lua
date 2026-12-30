local bar = require("lens.ui.statusline")
local state = require("lens.dashboard.state")
local util = require("lens.ui.util")

local M = {}

---@param result LensResult
---@return string
local function count(result)
	local shown = util.commas(#result.records)
	if result.total and result.total > #result.records then
		return shown .. " of " .. util.commas(result.total)
	end

	return shown
end

---@param source LensSource
---@return LensSegment[]
local function views(source)
	local out = {}
	for _, view in ipairs(source.views) do
		local active = view == state.view
		local label = (view.key and (view.key .. ":") or "") .. view.name .. (active and "*" or "")
		out[#out + 1] = { label, active and "LensFooterActive" or nil }
	end

	if not state.view.name then
		out[#out + 1] = { "Search*", "LensFooterActive" }
	end

	return out
end

---@return string left
---@return string right
local function render()
	local source = state.source
	if not source then
		return "", ""
	end

	local right = {}
	local result = state.result
	if not result then
		right[#right + 1] = { bar.spinner() .. " searching", "LensFooterActive" }
	elseif type(result) == "table" then
		if result.warning then
			right[#right + 1] = { result.warning, "LensFooterWarn" }
		end
		if #result.records > 0 then
			right[#right + 1] = { count(result) }
		end
	end
	right[#right + 1] = { source.name, "LensFooterActive" }
	if state.view.target then
		right[#right + 1] = { state.view.target }
	end

	return bar.format(views(source)), bar.format(right)
end

local statusline = bar.new({
	render = render,
	busy = function()
		return state.source ~= nil and state.result == nil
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
