local config = require("lens.config")
local help = require("lens.ui.help")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local ui = require("lens.ui.util")
local window = require("lens.ui.window")

local M = {}

local ns = vim.api.nvim_create_namespace("lens.inspector")
local MAX_KEY = 30

---@class LensInspectorState
---@field win integer|nil
---@field rec LensRecord|nil
---@field position string
---@field json boolean
local state = { position = "", json = false }

---@param rec LensRecord
---@return { [1]: string, [2]: string }[]
local function rows(rec)
	local out, pinned = {}, {}
	for _, name in ipairs(record.columns({ rec })) do
		if name == "time" then
			if rec.time then
				out[#out + 1] = { "time", time.format(rec.time, config.options.ui.time_format) }
			end
		elseif name ~= "document" then
			out[#out + 1] = { name, record.tostring(rec.fields[name]) }
			pinned[name] = true
		end
	end

	local keys = vim.tbl_keys(rec.fields)
	table.sort(keys)
	for _, key in ipairs(keys) do
		if not pinned[key] then
			out[#out + 1] = { key, record.tostring(rec.fields[key]) }
		end
	end

	return out
end

---@param rec LensRecord
---@return { lines: string[], hls: LensHighlight[], breakindent: string }
local function fields(rec)
	local list = rows(rec)
	local width = #"Field"
	for _, row in ipairs(list) do
		width = math.max(width, ui.width(row[1]))
	end
	width = math.min(width, MAX_KEY)

	local lines = { " " .. ui.pad("Field", width) .. "   Value", "" }
	local hls = { { line = 0, col = 0, end_col = #lines[1], group = "LensMuted" } }
	local function add(key, value)
		local prefix = " " .. ui.pad(key, width) .. "   "
		hls[#hls + 1] = { line = #lines, col = 0, end_col = #prefix, group = "LensMuted" }
		lines[#lines + 1] = prefix .. value
	end

	for _, row in ipairs(list) do
		for i, part in ipairs(vim.split(row[2], "\n", { plain = true })) do
			add(i == 1 and row[1] or "", (part:gsub("\t", "  "):gsub("[%z\1-\8\11-\31\127]", "")))
		end
	end

	return { lines = lines, hls = hls, breakindent = "column:" .. (width + 4) }
end

---@param rec LensRecord
---@return { lines: string[], hls: LensHighlight[], breakindent: string }
local function json(rec)
	local lines, hls = {}, {}
	for i, text in ipairs(ui.json(type(rec.raw) == "table" and rec.raw or rec.fields)) do
		lines[i] = " " .. text
		local _, key = text:find('^%s*"[^"]*":')
		if key then
			hls[#hls + 1] = { line = i - 1, col = 1, end_col = key + 1, group = "LensMuted" }
		end
	end

	return { lines = lines, hls = hls, breakindent = "shift:2" }
end

local function draw()
	if not state.rec or not M.is_open() then
		return
	end

	local win = state.win --[[@as integer]]
	local out = state.json and json(state.rec) or fields(state.rec)
	ui.set(vim.api.nvim_win_get_buf(win), ns, out.lines, out.hls)
	vim.wo[win].breakindentopt = out.breakindent

	local tabs = state.json and "%$LensMuted$Fields%*  JSON" or "Fields  %$LensMuted$JSON%*"
	vim.wo[win].winbar = " Inspector   " .. tabs .. "%=%$LensMuted$" .. state.position .. " "
end

local function switch()
	state.json = not state.json
	draw()
end

---@return boolean
function M.is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

---@param parent integer
---@return integer win
function M.open(parent)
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
	help.register(buf, "Log", {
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
