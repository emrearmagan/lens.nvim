local config = require("lens.config")
local history = require("lens.core.storage.history")
local icons = require("lens.ui.icons")
local prompt = require("lens.ui.prompt")
local providers = require("lens.providers")
local query = require("lens.completion.query")
local state = require("lens.dashboard.state")
local statusline = require("lens.ui.statusline")
local time = require("lens.core.logs.time")
local ui = require("lens.ui.util")
local util = require("lens.core.util")

local M = {}

local RANGES = { "5m", "15m", "30m", "1h", "4h", "12h", "24h", "7d", "30d", "all" }

---@param text string
---@param language string
---@param range string
local function search(text, language, range)
	if text == (state.view.query or "") and language == M.language().name and range == M.range() then
		return M.run()
	end

	local view = vim.deepcopy(state.view)
	view.name, view.key, view.query, view.language, view.range = nil, nil, text, language, range
	M.switch_view(view)
end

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
		local typed = not state.view.name
		local name = state.source.name
		local req = {
			query = state.view.query or "",
			language = M.language().name,
			filters = state.view.filters or {},
			range = range,
			sort = state.view.sort or "desc",
			size = config.options.page_size,
			target = state.view.target,
		}
		providers.get(state.source.type).search(state.source, req, function(serr, result)
			if id == state.search_id then
				state.result = result or serr
				if typed then
					history.add({
						query = req.query,
						source = name,
						language = req.language,
						total = result and result.total,
					})
				end
				require("lens.dashboard").render()
			end
		end)
	end

	require("lens.dashboard").render()
end

function M.edit_query()
	prompt.open({
		prompt = M.language().label,
		default = state.view.query or "",
		complete = function(arglead, before)
			local result = state.result
			local records = type(result) == "table" and result.records or {}
			return query.candidates({ language = M.language(), records = records, known = {} }, arglead, before)
		end,
		on_submit = function(text)
			search(vim.trim(text), M.language().name, M.range())
		end,
	})
end

function M.pick_history()
	local entries = vim.tbl_filter(function(entry)
		return entry.source == state.source.name
	end, history.list())
	if #entries == 0 then
		return statusline.notify("No searches yet")
	end

	local width, digits = 0, 0
	for _, entry in ipairs(entries) do
		width = math.max(width, ui.width(entry.query))
		digits = math.max(digits, #(entry.total and ui.commas(entry.total) or ""))
	end

	vim.ui.select(entries, {
		prompt = "Recent searches",
		format_item = function(entry)
			local total = entry.total and ui.commas(entry.total) or ""
			return string.format(
				"%s   %s   %s",
				ui.pad(entry.query, math.min(width, 50)),
				string.rep(" ", digits - #total) .. total,
				time.ago(entry.time)
			)
		end,
	}, function(entry)
		if entry then
			search(entry.query, entry.language, M.range())
		end
	end)
end

function M.pick_range()
	vim.ui.select(RANGES, {
		prompt = "Time range",
		format_item = function(range)
			local mark = range == M.range() and icons.dot or " "
			return mark .. " " .. range
		end,
	}, function(range)
		if range then
			search(state.view.query or "", M.language().name, range)
		end
	end)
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
