local config = require("lens.config")
local help = require("lens.ui.help")
local icons = require("lens.ui.icons")
local record = require("lens.core.logs.record")
local ui = require("lens.ui.util")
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
---@field rows table<integer, string>
local state = { records = {}, columns = {}, filters = {}, open = {}, rows = {} }

---@param filter LensFilter
---@return string
local function group(filter)
	return filter.negate and "LensStrike" or "LensAccent"
end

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
---@return { label: string, count: integer, filter?: LensFilter }[]
local function values(name)
	local list, seen = {}, {}
	for _, f in ipairs(state.filters) do
		if f.field == name and f.value ~= nil then
			local label = record.tostring(f.value)
			seen[label] = { label = label, count = 0, filter = f }
			list[#list + 1] = seen[label]
		end
	end
	for _, v in ipairs(record.top(state.records, name)) do
		if seen[v.label] then
			seen[v.label].count = v.count
		else
			list[#list + 1] = { label = v.label, count = v.count }
		end
	end

	return vim.list_slice(list, 1, TOP)
end

---@param lines string[]
---@param hls LensHighlight[]
---@param name string
---@param width integer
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
			hls[#hls + 1] = { line = n, col = 3, end_col = 3 + #label, group = group(v.filter) }
		end

		local line = "   " .. label
		if v.count > 0 then
			local percent = math.floor(v.count / #state.records * 100 + 0.5)
			local share = string.format("%5s", percent .. "%")
			line = "   " .. ui.pad(label, label_width) .. "  "
			local room = width - ui.width(line) - #share - 1
			local bar = ui.bar(percent, room)
			hls[#hls + 1] = { line = n, col = #line, end_col = #line + #bar, group = "LensAccent" }
			line = line .. ui.pad(bar, room) .. share
			hls[#hls + 1] = { line = n, col = #line - #share, end_col = #line, group = "LensMuted" }
		end
		lines[n + 1] = line
	end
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
		if i == columns + 1 and columns > 0 then
			lines[#lines + 1] = ""
		end

		local first = #lines + 1
		local open = is_open(name)
		local icon = open and icons.expanded or icons.collapsed
		local prefix = " " .. icon .. " "
		hls[#hls + 1] = { line = #lines, col = 1, end_col = 1 + #icon, group = "LensMuted" }
		for _, f in ipairs(state.filters) do
			if f.field == name and f.value == nil then
				hls[#hls + 1] = { line = #lines, col = #prefix, end_col = #prefix + #name, group = group(f) }
			end
		end
		lines[#lines + 1] = prefix .. name
		if open then
			value_lines(lines, hls, name, width)
		end

		for line = first, #lines do
			state.rows[line] = name
		end
	end

	ui.set(vim.api.nvim_win_get_buf(win), ns, lines, hls)
end

local function toggle()
	local line = vim.api.nvim_win_get_cursor(0)[1]
	local name = state.rows[line]
	if not name then
		return
	end

	while state.rows[line - 1] == name do
		line = line - 1
	end
	state.open[name] = not is_open(name)
	draw()
	vim.api.nvim_win_set_cursor(0, { line, 0 })
end

---@return boolean
function M.is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

---@param parent integer
---@return integer win
function M.open(parent)
	local buf = window.buffer({ filetype = "lens-fields", wipe = true })
	state.win = window.open(buf, { split = "left", win = parent, width = config.options.ui.sidebar.width }, {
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

	help.register(buf, "Fields", {
		{ "ui.select", "Show the values", toggle },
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
