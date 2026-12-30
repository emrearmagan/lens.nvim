local config = require("lens.config")
local icons = require("lens.ui.icons")
local providers = require("lens.providers")
local state = require("lens.dashboard.state")
local statusline = require("lens.ui.statusline")
local util = require("lens.core.util")

local M = {}

---@class LensView
---@field name string
---@field configured LensViewConfig|nil
---@field source LensSource
---@field query string
---@field language LensLanguage
---@field range string
---@field target string|nil

---@param source LensSource
---@param name string|nil
---@return LensLanguage
local function language_of(source, name)
	local languages = providers.get(source.type).languages
	for _, language in ipairs(languages) do
		if language.name == name then
			return language
		end
	end

	return languages[1]
end

---@param source LensSource
---@param configured? LensViewConfig
---@return LensView
local function new(source, configured)
	local spec = configured or {}

	return {
		name = spec.name or "Search",
		configured = configured,
		source = source,
		query = spec.query or "",
		language = language_of(source, spec.language),
		range = spec.range or source.range or config.options.range,
		target = spec.target,
	}
end

---@param source LensSource
---@return LensView
local function first(source)
	return new(source, source.views[1])
end

---@param source LensSource
---@param name string
---@return LensViewConfig|nil
local function find_view(source, name)
	for _, view in ipairs(source.views) do
		if view.name == name then
			return view
		end
	end
end

---@param opts { source?: string, view?: string }
---@return LensView|nil
function M.from_opts(opts)
	local source = state.view and state.view.source or config.sources[1]
	if opts.source then
		source = config.source(opts.source)
		if not source then
			statusline.notify("Unknown source: " .. opts.source, vim.log.levels.ERROR)
			return nil
		end
	end

	if opts.view then
		local configured = find_view(source, opts.view)
		if not configured then
			statusline.notify(string.format("No view %s on %s", opts.view, source.name), vim.log.levels.ERROR)
			return nil
		end
		return new(source, configured)
	end

	if not opts.source and state.view then
		return state.view
	end

	return first(source)
end

---@param view LensViewConfig
function M.switch_view(view)
	require("lens.dashboard").show(new(state.view.source, view))
end

---@param delta integer
function M.cycle_view(delta)
	local views = state.view.source.views
	if #views > 0 then
		M.switch_view(util.cycle(views, state.view.configured, delta))
	end
end

function M.pick_source()
	local current = state.view.source
	vim.ui.select(config.sources, {
		prompt = "Source",
		format_item = function(source)
			local mark = source == current and icons.dot or " "
			return string.format("%s %s  (%s)", mark, source.name, source.type)
		end,
	}, function(source)
		if source and source ~= current then
			require("lens.dashboard").show(first(source))
		end
	end)
end

return M
