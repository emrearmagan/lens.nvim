local config = require("lens.config")
local fields = require("lens.dashboard.panel.fields")
local histogram = require("lens.ui.histogram")
local history = require("lens.core.storage.history")
local icons = require("lens.ui.icons")
local inspector = require("lens.dashboard.panel.inspector")
local logger = require("lens.core.logger")
local prompt = require("lens.ui.prompt")
local providers = require("lens.providers")
local query = require("lens.completion.query")
local record = require("lens.core.logs.record")
local results = require("lens.dashboard.render.results")
local state = require("lens.dashboard.state")
local bar = require("lens.ui.statusline")
local time = require("lens.core.logs.time")
local ui = require("lens.ui.util")
local util = require("lens.core.util")

local M = {}

local RANGES = { "5m", "15m", "30m", "1h", "4h", "12h", "24h", "7d", "30d", "all" }
local FOLLOW_MS = 2000
local SURROUNDING_MS = 60 * 60 * 1000

local function stop_stream()
	if state.stream then
		state.stream()
		state.stream = nil
	end
end

---@param id integer
local function poll(id)
	vim.defer_fn(function()
		if id ~= state.search_id or not state.following then
			return
		end

		if M.at_newest() then
			M.run(true)
		else
			poll(id)
		end
	end, FOLLOW_MS)
end

---@param records LensRecord[]
local function prepend(records)
	local result = state.result --[[@as LensResult]]

	-- Page 2 needs a cursor, and only a search gives one.
	if #result.records + #records > config.options.page_size and not result.next then
		return M.run(true)
	end

	local all = {}
	for i = #result.records, 1, -1 do
		all[#all + 1] = result.records[i]
	end
	vim.list_extend(all, records)
	record.sort(all, "desc")
	result.records = vim.list_slice(all, 1, config.options.page_size)
	result.total = result.total and result.total + #records
	require("lens.dashboard").render()
end

---@param id integer
local function follow(id)
	local provider = providers.get(state.source.type) --[[@as LensProvider]]
	if provider.follow and M.at_newest() and type(state.result) == "table" then
		-- New logs come after the searched range.
		local req = vim.tbl_extend("force", state.request, { range = {} })
		state.stream = provider.follow(state.source, req, function(records)
			if #records == 0 then
				return
			elseif not M.at_newest() then
				-- Paused: one search catches up once back on the newest log.
				stop_stream()
				return poll(id)
			end
			prepend(records)
		end, function(_, err)
			state.stream = nil
			state.following = false
			bar.notify(err or "Follow ended", err and "error" or nil)
		end)
	end

	if not state.stream then
		poll(id)
	end
end

-- Pickers have no colors, so excluded filters need the word.
---@param filter LensFilter
---@return string
local function filter_text(filter)
	return (filter.negate and "NOT " or "") .. results.filter_label(filter)
end

---@return LensRecord[]
local function page_records()
	local result = state.result
	return type(result) == "table" and result.records or {}
end

---@param records LensRecord[]
---@param anchor { time: integer, fields: table<string, any> }
local function focus(records, anchor)
	for i, rec in ipairs(records) do
		if rec.time == anchor.time and vim.deep_equal(rec.fields, anchor.fields) then
			return vim.api.nvim_win_set_cursor(state.win, { state.first + i - 1, 0 })
		end
	end
end

---@param req LensRequest
---@return LensRequestStart
local function searcher(req)
	return function(done)
		return providers.get(state.source.type).search(state.source, req, done)
	end
end

---@param req LensRequest
---@param anchor { time: integer, fields: table<string, any> }
---@param on_done fun(err: string|nil, result: LensResult|nil)
local function search_around(req, anchor, on_done)
	local size = math.floor(req.size / 2)
	local function side(from, to, sort)
		return searcher(vim.tbl_extend("force", req, { range = { from = from, to = to }, sort = sort, size = size }))
	end

	-- A log's time is cut to the millisecond, so the log itself can be up to 1ms later.
	local at = anchor.time + 1
	state.requests.all({ side(req.range.from, at, "desc"), side(at, req.range.to, "asc") }, function(err, sides)
		if not sides then
			return on_done(err)
		end

		-- Both sides can find the logs at `at`, and logs without a time pass any range.
		local older = sides[1]
		local newer = sides[2]
		local records = {}
		for i = #older.records, 1, -1 do
			local rec = older.records[i]
			if rec.time and rec.time < at then
				records[#records + 1] = rec
			end
		end
		for _, rec in ipairs(newer.records) do
			if rec.time then
				records[#records + 1] = rec
			end
		end
		on_done(nil, { records = records, warning = older.warning or newer.warning })
		focus(records, anchor)
	end)
end

---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
local function send(req, on_done)
	local anchor = state.anchor
	if anchor and anchor.view == state.view then
		return search_around(req, anchor, on_done)
	end
	state.requests.run(searcher(req), on_done)
end

---@param req LensRequest
local function fetch_histogram(req)
	local provider = providers.get(state.source.type) --[[@as LensProvider]]
	state.histogram_requests.cancel()
	if not (config.options.ui.histogram and provider.histogram and req.range.from) then
		state.histogram = false
		return
	end

	local range = { from = req.range.from, to = req.range.to or time.now() }
	local step = histogram.step(range, vim.api.nvim_win_get_width(state.win) - 2)
	state.histogram = nil
	state.histogram_requests.run(function(done)
		return provider.histogram(state.source, req, step, done)
	end, function(err, buckets)
		if not buckets then
			logger.error("Histogram failed", { source = state.source.name, error = err })
		end
		state.histogram = buckets and histogram.bars(buckets, range, step) or false
		require("lens.dashboard").render()
	end)
end

---@param page integer
---@param quiet? boolean
local function fetch(page, quiet)
	stop_stream()
	state.requests.cancel()
	state.search_id = state.search_id + 1
	state.page = page
	if not quiet then
		state.result = nil
	end
	local id = state.search_id
	local typed = page == 1 and not state.view.name and not quiet
	local name = state.source.name
	local req = vim.tbl_extend("force", state.request, { cursor = state.cursors[page] })
	send(req, function(err, result)
		state.result = result or err
		if typed then
			history.add({
				query = req.query,
				source = name,
				language = req.language,
				filters = req.filters,
				total = result and result.total,
			})
		end
		require("lens.dashboard").render()
		if state.following then
			follow(id)
		end
	end)
	if page == 1 and not quiet then
		fetch_histogram(req)
	end

	if not quiet then
		require("lens.dashboard").render()
	end
end

---@return LensRecord|nil
---@return string position
local function under_cursor()
	local result = state.result
	if type(result) ~= "table" or not state.first then
		return nil, ""
	end

	local i = vim.api.nvim_win_get_cursor(state.win)[1] - state.first + 1
	if not result.records[i] then
		return nil, ""
	end

	local offset = (state.page - 1) * config.options.page_size
	local total = result.total or (not result.next and offset + #result.records) or nil
	local n = ui.number(offset + i)
	return result.records[i], total and (n .. " of " .. ui.number(total)) or n
end

---@return { query: string, language: LensLanguageName, range: string, filters: LensFilter[], sort: "desc"|"asc" }
local function current()
	return {
		query = state.view.query or "",
		language = M.language().name,
		range = M.range(),
		filters = state.view.filters or {},
		sort = state.view.sort or "desc",
	}
end

---@param changes LensViewConfig
---@return LensViewConfig
local function search_view(changes)
	local view = vim.tbl_extend("force", vim.deepcopy(state.view), changes)
	view.name, view.key = nil, nil
	return view
end

---@param items { name: string }[]
---@return integer
local function name_width(items)
	local width = 0
	for _, item in ipairs(items) do
		width = math.max(width, ui.width(item.name))
	end
	return width
end

---@param changes { query?: string, language?: LensLanguageName, range?: string, filters?: LensFilter[], sort?: "desc"|"asc", target?: string }
local function search(changes)
	local now = current()
	local wanted = vim.tbl_extend("force", now, changes)
	-- Following keeps the newest logs on top, so oldest first ends it.
	if wanted.sort == "asc" then
		state.following = false
	end
	if vim.deep_equal(wanted, now) then
		return M.run()
	end

	M.switch_view(search_view(wanted))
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

---@param quiet? boolean
function M.run(quiet)
	local now = current()
	local range, err = time.resolve(now.range)
	if not range then
		state.requests.cancel()
		state.search_id = state.search_id + 1
		state.page, state.result = 1, err
		return require("lens.dashboard").render()
	end

	state.request =
		vim.tbl_extend("force", now, { range = range, size = config.options.page_size, target = state.view.target })
	fetch(1, quiet)
end

---@return boolean
function M.at_newest()
	return state.page == 1 and (not state.first or vim.api.nvim_win_get_cursor(state.win)[1] <= state.first)
end

function M.toggle_follow()
	state.following = not state.following
	if not state.following then
		stop_stream()
		return require("lens.dashboard.statusline").refresh()
	end

	if state.first then
		vim.api.nvim_win_set_cursor(state.win, { state.first, 0 })
	end
	search({ sort = "desc" })
end

function M.toggle_sort()
	search({ sort = current().sort == "desc" and "asc" or "desc" })
end

function M.trace()
	local rec = under_cursor()
	if not rec then
		return
	end

	for _, name in ipairs(config.options.correlation_fields) do
		local value = rec.fields[name]
		if value ~= nil then
			return search({ query = "", filters = { { field = name, value = value } }, sort = "asc" })
		end
	end
	bar.notify("No trace or request id on this log")
end

function M.surrounding()
	local rec = under_cursor()
	if not rec then
		return
	elseif not rec.time then
		return bar.notify("This log has no time")
	end

	local view = search_view({
		query = "",
		filters = rec.stream or {},
		range = time.iso(rec.time - SURROUNDING_MS) .. ".." .. time.iso(rec.time + SURROUNDING_MS),
		sort = "asc",
	})
	state.following = false
	state.anchor = { view = view, time = rec.time, fields = rec.fields }
	M.switch_view(view)
end

function M.next_page()
	local result = state.result
	if type(result) ~= "table" then
		return
	elseif not result.next then
		return bar.notify("No more results")
	end

	state.cursors[state.page + 1] = result.next
	fetch(state.page + 1)
end

function M.previous_page()
	if state.page > 1 then
		fetch(state.page - 1)
	end
end

function M.first_page()
	if state.page > 1 then
		fetch(1)
	end
end

function M.edit_query()
	local provider = providers.get(state.source.type) --[[@as LensProvider]]
	local known = {}
	if provider.fields then
		provider.fields(state.source, state.request, function(_, list)
			known = list or {}
		end)
	end

	prompt.open({
		prompt = M.language().label,
		default = state.view.query or "",
		complete = function(arglead, before)
			local ctx = { language = M.language(), records = page_records(), known = known }
			return query.candidates(ctx, arglead, before)
		end,
		on_submit = function(text)
			search({ query = vim.trim(text) })
		end,
	})
end

function M.pick_history()
	local entries = vim.tbl_filter(function(entry)
		return entry.source == state.source.name
	end, history.list())
	if #entries == 0 then
		return bar.notify("No searches yet")
	end

	local labels, width, digits = {}, 0, 0
	for _, entry in ipairs(entries) do
		local filters = entry.filters or {}
		local label = entry.query
		if label == "" and #filters == 1 then
			label = filter_text(filters[1])
		elseif #filters > 0 then
			label = vim.trim(label .. "   " .. #filters .. (#filters == 1 and " filter" or " filters"))
		end
		labels[entry] = label
		width = math.max(width, ui.width(label))
		digits = math.max(digits, #(entry.total and ui.number(entry.total) or ""))
	end

	vim.ui.select(entries, {
		prompt = "Recent searches",
		format_item = function(entry)
			local total = entry.total and ui.number(entry.total) or ""
			return string.format(
				"%s   %s   %s",
				ui.pad(labels[entry], math.min(width, 50)),
				string.rep(" ", digits - #total) .. total,
				time.ago(entry.time)
			)
		end,
	}, function(entry)
		if entry then
			search({ query = entry.query, language = entry.language, filters = entry.filters or {} })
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
			search({ range = range })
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
	local width = name_width(config.sources)
	vim.ui.select(config.sources, {
		prompt = "Source",
		format_item = function(source)
			local mark = source == state.source and icons.dot or " "
			return string.format("%s %s   %s", mark, ui.pad(source.name, width), source.type)
		end,
	}, function(source)
		if source and source ~= state.source then
			require("lens.dashboard").show(source, source.views[1])
		end
	end)
end

function M.pick_target()
	local provider = providers.get(state.source.type) --[[@as LensProvider]]
	if not provider.targets then
		return bar.notify("This source has nothing to pick")
	end

	provider.targets(state.source, state.request, function(err, targets)
		if not targets then
			return bar.notify(err or "Nothing to pick", "error")
		end

		local width = name_width(targets)
		vim.ui.select(targets, {
			prompt = "Index, container or file",
			format_item = function(target)
				local mark = target.name == state.view.target and icons.dot or " "
				return string.format("%s %s   %s", mark, ui.pad(target.name, width), target.description or "")
			end,
		}, function(target)
			if target then
				search({ target = target.name })
			end
		end)
	end)
end

---@param filter LensFilter
function M.filter(filter)
	local filters = {}
	local again = false
	for _, f in ipairs(state.view.filters or {}) do
		if vim.deep_equal(f, filter) then
			again = true
		elseif f.field ~= filter.field or not vim.deep_equal(f.value, filter.value) then
			filters[#filters + 1] = f
		end
	end
	if not again then
		filters[#filters + 1] = filter
	end
	search({ filters = filters })
end

function M.pick_filter()
	local filters = state.view.filters or {}
	if #filters == 0 then
		return bar.notify("No filters")
	end

	local items = { "Clear all" }
	for _, f in ipairs(filters) do
		items[#items + 1] = filter_text(f)
	end

	vim.ui.select(items, { prompt = "Remove filter" }, function(_, i)
		if i == 1 then
			search({ filters = {} })
		elseif i then
			local rest = vim.deepcopy(filters)
			table.remove(rest, i - 1)
			search({ filters = rest })
		end
	end)
end

function M.refresh_fields()
	if fields.is_open() then
		local records = page_records()
		fields.show(records, state.view.columns or record.columns(records), state.view.filters or {})
	end
end

---@param field string
function M.toggle_column(field)
	local columns = state.view.columns or record.columns(page_records())
	local rest = vim.tbl_filter(function(name)
		return name ~= field
	end, columns)
	if #rest == #columns then
		-- Before the last column, which gets the room that's left.
		table.insert(rest, math.max(#rest, 1), field)
	end
	state.view.columns = rest
	require("lens.dashboard").render()
end

function M.toggle_fields()
	if fields.is_open() then
		return fields.close()
	end

	local win = fields.open(state.win, M.filter, M.toggle_column)
	require("lens.dashboard.statusline").attach(win)
	M.refresh_fields()
end

function M.refresh_inspector()
	if inspector.is_open() then
		inspector.show(under_cursor())
	end
end

---@return LensHistogramBar|nil
function M.bars()
	local bars = state.histogram
	local row = vim.fn.line(".")
	if
		not bars
		or vim.api.nvim_get_current_win() ~= state.win
		or row ~= state.histogram_line
		or vim.fn.line("v") ~= row
	then
		return nil
	end

	-- Bars start after a space. "v" is the other end of a visual selection, or the cursor.
	local width = vim.api.nvim_win_get_width(state.win) - 2
	return histogram.pick(bars, width, vim.fn.virtcol(".") - 1, vim.fn.virtcol("v") - 1)
end

function M.select()
	local bars = M.bars()
	if vim.fn.mode() ~= "n" then
		vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
	end
	if bars then
		return search({ range = time.iso(bars.from) .. ".." .. time.iso(bars.to) })
	end
	M.toggle_inspector()
end

function M.toggle_inspector()
	if inspector.is_open() then
		return inspector.close()
	end

	if state.result and not under_cursor() then
		return
	end

	local win = inspector.open(state.win, M.filter)
	require("lens.dashboard.statusline").attach(win)
	M.refresh_inspector()
end

function M.copy_log()
	local rec = under_cursor()
	if not rec then
		return
	end

	ui.yank_record(rec)
	bar.notify("Copied the log", "success")
end

return M
