local config = require("lens.config")
local icons = require("lens.ui.icons")
local providers = require("lens.providers")
local state = require("lens.dashboard.state")
local time = require("lens.core.logs.time")
local ui = require("lens.ui.util")
local util = require("lens.core.util")

local M = {}

---@return LensLanguage
function M.language()
	local languages = providers.get(state.source.type).languages
	for _, language in ipairs(languages) do
		if language.name == state.view.language then
			return language
		end
	end

	return languages[1]
end

---@return string
function M.range()
	return state.view.range or state.source.range or config.options.range
end

function M.run()
	state.search_id = state.search_id + 1
	local id = state.search_id
	local range, err = time.resolve(M.range())
	state.result = err
	if range then
		providers.get(state.source.type).search(state.source, {
			query = state.view.query or "",
			language = M.language().name,
			filters = state.view.filters or {},
			range = range,
			sort = state.view.sort or "desc",
			size = config.options.page_size,
			target = state.view.target,
		}, function(serr, result)
			if id == state.search_id then
				state.result = result or serr
				require("lens.dashboard").render()
			end
		end)
	end

	require("lens.dashboard").render()
end

---@param view LensViewConfig
function M.switch_view(view)
	require("lens.dashboard").show(state.source, view)
end

---@param delta integer
function M.cycle_view(delta)
	local views = state.source.views
	if #views > 0 then
		M.switch_view(util.cycle(views, state.view, delta))
	end
end

function M.pick_source()
	local current = state.source
	local width = 0
	for _, source in ipairs(config.sources) do
		width = math.max(width, ui.width(source.name))
	end

	vim.ui.select(config.sources, {
		prompt = "Source",
		format_item = function(source)
			local mark = source == current and icons.dot or " "
			return string.format("%s %s   %s", mark, ui.pad(source.name, width), source.type)
		end,
	}, function(source)
		if source and source ~= current then
			require("lens.dashboard").show(source, source.views[1])
		end
	end)
end

return M
