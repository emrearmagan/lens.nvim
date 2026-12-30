local bar = require("lens.ui.statusline")
local config = require("lens.config")
local help = require("lens.ui.help")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local ui = require("lens.ui.util")
local util = require("lens.core.util")
local window = require("lens.ui.window")

local M = {}

local ns = vim.api.nvim_create_namespace("lens.inspector")
local MAX_KEY = 30

---@class LensInspectorRow
---@field label string
---@field text string
---@field field? string

---@class LensInspectorState
---@field win integer|nil
---@field rec LensRecord|nil
---@field position string
---@field json boolean
---@field rows table<integer, LensInspectorRow>
local state = { position = "", json = false, rows = {} }

---@param rec LensRecord
---@return LensInspectorRow[]
local function rows(rec)
	local out, pinned = {}, {}
	for _, name in ipairs(record.columns({ rec })) do
		if name == "time" then
			if rec.time then
				out[#out + 1] = { label = "time", text = time.format(rec.time, config.options.ui.time_format) }
			end
		elseif name ~= "document" then
			out[#out + 1] = { label = name, text = record.tostring(rec.fields[name]), field = name }
			pinned[name] = true
		end
	end

	local keys = vim.tbl_keys(rec.fields)
	table.sort(keys)
	for _, key in ipairs(keys) do
		if not pinned[key] then
			out[#out + 1] = { label = key, text = record.tostring(rec.fields[key]), field = key }
		end
	end

	return out
end

---@param rec LensRecord
---@return { lines: string[], hls: LensHighlight[], breakindent: string, rows: table<integer, LensInspectorRow> }
local function fields(rec)
	local list = rows(rec)
	local width = #"Field"
	for _, row in ipairs(list) do
		width = math.max(width, ui.width(row.label))
	end
	width = math.min(width, MAX_KEY)

	local lines = { " " .. ui.pad("Field", width) .. "   Value", "" }
	local hls = { { line = 0, col = 0, end_col = #lines[1], group = "LensMuted" } }
	local at = {}
	for _, row in ipairs(list) do
		for i, part in ipairs(vim.split(row.text, "\n", { plain = true })) do
			local prefix = " " .. ui.pad(i == 1 and row.label or "", width) .. "   "
			hls[#hls + 1] = { line = #lines, col = 0, end_col = #prefix, group = "LensMuted" }
			lines[#lines + 1] = prefix .. part:gsub("\t", "  "):gsub("[%z\1-\8\11-\31\127]", "")
			at[#lines] = row
		end
	end

	return { lines = lines, hls = hls, breakindent = "column:" .. (width + 4), rows = at }
end

---@param rec LensRecord
---@return { lines: string[], hls: LensHighlight[], breakindent: string, rows: table<integer, LensInspectorRow> }
local function json(rec)
	local lines, hls = {}, {}
	for i, text in ipairs(ui.json(type(rec.raw) == "table" and rec.raw or rec.fields)) do
		lines[i] = " " .. text
		local _, key = text:find('^%s*"[^"]*":')
		if key then
			hls[#hls + 1] = { line = i - 1, col = 1, end_col = key + 1, group = "LensMuted" }
		end
	end

	return { lines = lines, hls = hls, breakindent = "shift:2", rows = {} }
end

local function draw()
	if not state.rec or not M.is_open() then
		return
	end

	local win = state.win --[[@as integer]]
	local out = state.json and json(state.rec) or fields(state.rec)
	ui.set(vim.api.nvim_win_get_buf(win), ns, out.lines, out.hls)
	vim.wo[win].breakindentopt = out.breakindent
	state.rows = out.rows

	local tabs = state.json and "%$LensMuted$Fields%*  JSON" or "Fields  %$LensMuted$JSON%*"
	vim.wo[win].winbar = " Inspector   " .. tabs .. "%=%$LensMuted$" .. state.position .. " "
end

local function switch()
	state.json = not state.json
	draw()
end

---@return LensInspectorRow|nil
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
		ui.yank(row.text)
		bar.notify("Copied " .. row.label, "success")
	end
end

local function copy_log()
	local rec = state.rec --[[@as LensRecord]]
	ui.yank(table.concat(ui.json(type(rec.raw) == "table" and rec.raw or rec.fields), "\n"))
	bar.notify("Copied the log", "success")
end

---@return boolean
function M.is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

---@param parent integer
---@param on_filter fun(filter: LensFilter)
---@return integer win
function M.open(parent, on_filter)
	local buf = window.buffer({ filetype = "lens-record", wipe = true })
	local width = math.floor(vim.api.nvim_win_get_width(parent) * 0.4)
	state.win = window.open(buf, { split = "right", win = parent, width = width }, {
		number = false,
		relativenumber = false,
		signcolumn = "no",
		foldcolumn = "0",
		statuscolumn = "",
		colorcolumn = "",
		spell = false,
		list = false,
		wrap = true,
		linebreak = true,
		breakindent = true,
		cursorline = true,
		winfixwidth = true,
		winfixbuf = true,
		fillchars = "eob: ",
	})

	---@param negate boolean
	local function filter(negate)
		local row = row_under_cursor()
		if not row then
			return
		elseif not row.field then
			return bar.notify("Filter by time with the time range", "warn")
		end

		local value = state.rec.fields[row.field]
		on_filter({ field = row.field, value = type(value) == "table" and value[1] or value, negate = negate or nil })
	end

	help.register(buf, "Log", {
		{ "logs.include", "Filter for the value", util.partial(filter, false) },
		{ "logs.exclude", "Filter out the value", util.partial(filter, true) },
		{ "ui.copy", "Copy the value", copy },
		{ "ui.copy_record", "Copy the log", copy_log },
		{ "ui.next_view", "Next view", switch },
		{ "ui.previous_view", "Previous view", switch },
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

---@param rec LensRecord
---@param position string
function M.show(rec, position)
	state.rec, state.position = rec, position
	draw()
end

return M
