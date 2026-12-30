local bar = require("lens.ui.statusline")
local config = require("lens.config")
local keymaps = require("lens.core.keymaps")
local state = require("lens.dashboard.state")
local util = require("lens.ui.util")

local M = {}

---@param result LensResult
---@return string
local function count(result)
	local shown = #result.records
	if state.page == 1 and not result.next then
		return util.commas(shown)
	end

	local first = (state.page - 1) * config.options.page_size + 1
	local text = util.commas(first) .. "-" .. util.commas(first + shown - 1)
	return result.total and (text .. " of " .. util.commas(result.total)) or text
end

---@param source LensSource
---@return LensSegment[]
local function views(source)
	local out = {}
	for _, view in ipairs(source.views) do
		local label = (view.key and (view.key .. " ") or "") .. view.name
		out[#out + 1] = { label, view == state.view and "LensFooterActive" or nil }
	end

	if not state.view.name then
		out[#out + 1] = { "Search", "LensFooterActive" }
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
			right[#right + 1] = { count(result), "LensFooter" }
		end
	end
	right[#right + 1] = { source.name }
	if state.view.target then
		right[#right + 1] = { state.view.target }
	end

	local line = bar.format(right)
	local help = keymaps.resolve("ui.help")
	if help then
		line = line .. "   " .. bar.format({ { help[1], "LensFooter" }, { "help" } }, " ")
	end

	return bar.format(views(source)), line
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
