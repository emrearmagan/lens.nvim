local bar = require("lens.ui.statusline")
local config = require("lens.config")
local help = require("lens.ui.help")
local highlights = require("lens.ui.highlights")
local icons = require("lens.ui.icons")
local record = require("lens.core.logs.record")
local ui = require("lens.ui.util")
local util = require("lens.core.util")
local window = require("lens.ui.window")

local M = {}

local ns = vim.api.nvim_create_namespace("lens.fields")
local TOP = 5
local MAX_LABEL = 16

---@class LensFieldsState
---@field win integer|nil
---@field records LensRecord[]
---@field columns string[]
---@field filters LensFilter[]
---@field open table<string, boolean>
---@field rows table<integer, { field: string, value?: any }>
local state = { records = {}, columns = {}, filters = {}, open = {}, rows = {} }

---@param name string
---@return boolean
local function is_open(name)
	if state.open[name] ~= nil then
		return state.open[name]
	end
	for _, f in ipairs(state.filters) do
		if f.field == name and f.value ~= nil then
			return true
		end
	end
	return false
end

---@param name string
---@return boolean
local function derived(name)
	for _, rec in ipairs(state.records) do
		if rec.derived and rec.derived[name] then
			return true
		end
	end
	return false
end

-- Table columns first, then the rest. Filtered fields stay even when the page has none.
---@return string[] names
---@return integer columns
local function names()
	local present = {}
	for _, f in ipairs(record.fields(state.records)) do
		present[f.name] = true
	end
	for _, f in ipairs(state.filters) do
		present[f.field] = true
	end

	local list = vim.tbl_filter(function(name)
		return present[name]
	end, state.columns)
	local columns = #list
	for _, name in ipairs(list) do
		present[name] = nil
	end
	local rest = vim.tbl_keys(present)
	table.sort(rest)

	return vim.list_extend(list, rest), columns
end

-- Filtered values first, since excluded ones are gone from the page.
---@param name string
---@return { label: string, value: any, count: integer, filter?: LensFilter }[]
local function values(name)
	local list, seen = {}, {}
	for _, f in ipairs(state.filters) do
		if f.field == name and f.value ~= nil then
			local label = record.tostring(f.value)
			seen[label] = { label = label, value = f.value, count = 0, filter = f }
			list[#list + 1] = seen[label]
		end
	end
	for _, v in ipairs(record.top(state.records, name)) do
		if seen[v.label] then
			seen[v.label].count = v.count
		else
			list[#list + 1] = { label = v.label, value = v.value, count = v.count }
		end
	end

	return vim.list_slice(list, 1, TOP)
end

---@param lines string[]
---@param hls LensHighlight[]
---@param name string
---@param width integer
---@return { value: any }[] drawn
local function value_lines(lines, hls, name, width)
	local list = values(name)
	local label_width = 0
	for _, v in ipairs(list) do
		label_width = math.max(label_width, ui.width(ui.oneline(v.label)))
	end
	label_width = math.min(label_width, MAX_LABEL)

	for _, v in ipairs(list) do
		local n = #lines
		local label = ui.truncate(ui.oneline(v.label), label_width)
		if v.filter then
			hls[#hls + 1] = { line = n, col = 3, end_col = 3 + #label, group = highlights.filter(v.filter) }
		end

		local line = "   " .. label
		if v.count > 0 then
			local percent = math.floor(v.count / #state.records * 100 + 0.5)
			local share = string.format("%5s", percent .. "%")
			line = "   " .. ui.pad(label, label_width) .. "  "
			local room = width - ui.width(line) - #share - 1
			local filled = ui.bar(percent, room)
			hls[#hls + 1] = { line = n, col = #line, end_col = #line + #filled, group = "LensAccent" }
			line = line .. ui.pad(filled, room) .. share
			hls[#hls + 1] = { line = n, col = #line - #share, end_col = #line, group = "LensMuted" }
		end
		lines[n + 1] = line
	end

	return list
end

local function draw()
	if not M.is_open() then
		return
	end

	local win = state.win --[[@as integer]]
	local width = vim.api.nvim_win_get_width(win)
	local lines, hls = {}, {}
	state.rows = {}

	local list, columns = names()
	for i, name in ipairs(list) do
		local title = i == 1 and columns > 0 and "Columns"
			or i == columns + 1 and ("Fields (" .. #list - columns .. ")")
		if title then
			if i > 1 then
				lines[#lines + 1] = ""
			end
			hls[#hls + 1] = { line = #lines, col = 0, end_col = #title + 1, group = "LensMuted" }
			lines[#lines + 1] = " " .. title
		end

		local open = is_open(name)
		local icon = open and icons.expanded or icons.collapsed
		local prefix = " " .. icon .. " "
		hls[#hls + 1] = { line = #lines, col = 1, end_col = 1 + #icon, group = "LensMuted" }
		if derived(name) then
			hls[#hls + 1] = { line = #lines, col = #prefix, end_col = #prefix + #name, group = "LensMuted" }
		end
		for _, f in ipairs(state.filters) do
			if f.field == name and f.value == nil then
				hls[#hls + 1] =
					{ line = #lines, col = #prefix, end_col = #prefix + #name, group = highlights.filter(f) }
			end
		end
		lines[#lines + 1] = prefix .. name
		state.rows[#lines] = { field = name }
		if open then
			local field_line = #lines
			for j, v in ipairs(value_lines(lines, hls, name, width)) do
				state.rows[field_line + j] = { field = name, value = v.value }
			end
		end
	end

	ui.set(vim.api.nvim_win_get_buf(win), ns, lines, hls)
end

---@return { field: string, value?: any }|nil
local function row_under_cursor()
	local row = state.rows[vim.api.nvim_win_get_cursor(0)[1]]
	if not row then
		bar.notify("No field here", "warn")
	end
	return row
end

local function copy()
	local row = row_under_cursor()
	if row then
		local text = row.value == nil and row.field or record.tostring(row.value)
		ui.yank(text)
		bar.notify("Copied " .. text, "success")
	end
end

local function toggle()
	local row = row_under_cursor()
	if row then
		state.open[row.field] = not is_open(row.field)
		draw()
	end
end

---@return boolean
function M.is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

---@param parent integer
---@param on_filter fun(filter: LensFilter)
---@param on_column fun(field: string)
---@return integer win
function M.open(parent, on_filter, on_column)
	local buf = window.buffer({ filetype = "lens-fields", wipe = true })
	local width = math.floor(vim.api.nvim_win_get_width(parent) * config.options.ui.fields.width)
	state.win = window.open(buf, { split = "left", win = parent, width = width }, {
		number = false,
		relativenumber = false,
		signcolumn = "no",
		foldcolumn = "0",
		statuscolumn = "",
		colorcolumn = "",
		spell = false,
		list = false,
		wrap = false,
		cursorline = true,
		winfixwidth = true,
		winfixbuf = true,
		winbar = " Fields",
		fillchars = "eob: ",
	})

	-- On a field line the filter has no value, so it matches logs that have the field.
	---@param negate boolean
	local function filter(negate)
		local row = row_under_cursor()
		if row then
			on_filter({ field = row.field, value = row.value, negate = negate or nil })
		end
	end

	local function column()
		local row = row_under_cursor()
		if row then
			on_column(row.field)
		end
	end

	help.register(buf, "Fields", {
		{ "ui.select", "Show the values", toggle },
		{ "logs.toggle_column", "Show or hide as a column", column },
		{ "logs.include", "Filter for the field or value", util.partial(filter, false) },
		{ "logs.exclude", "Filter out the field or value", util.partial(filter, true) },
		{ "ui.copy", "Copy the field or value", copy },
		{ "ui.help", "Show keys", help.show },
		{ "ui.close", "Close", M.close },
	})

	return state.win
end

function M.close()
	if M.is_open() then
		vim.api.nvim_win_close(state.win, true)
	end
	state.win = nil
end

---@param records LensRecord[]
---@param columns string[]
---@param filters LensFilter[]
function M.show(records, columns, filters)
	state.records = records
	state.columns = columns
	state.filters = filters
	draw()
end

return M
