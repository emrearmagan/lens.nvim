local bar = require("lens.ui.statusline")
local state = require("lens.dashboard.state")

local M = {}

---@param current LensView
---@return LensSegment[]
local function views(current)
	local out = {}
	for _, view in ipairs(current.source.views) do
		local active = view == current.configured
		local label = (view.key and (view.key .. ":") or "") .. view.name .. (active and "*" or "")
		out[#out + 1] = { label, active and "LensFooterAccent" or nil }
	end

	if not current.configured then
		out[#out + 1] = { current.name .. "*", "LensFooterAccent" }
	end

	return out
end

---@return string left
---@return string right
local function render()
	local view = state.view
	if not view then
		return "", ""
	end

	local right = { { view.source.name, "LensFooterAccent" } }
	if view.target then
		right[2] = { view.target }
	end

	return bar.format(views(view)), bar.format(right)
end

local statusline = bar.new({ render = render })

---@param win integer
function M.attach(win)
	statusline:attach(win)
end

function M.refresh()
	statusline:refresh()
end

return M
