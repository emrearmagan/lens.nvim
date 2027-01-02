local keymaps = require("lens.core.keymaps")
local util = require("lens.ui.util")
local window = require("lens.ui.window")

local M = {}

local ARROW = " → "
local GAP = "    "

---@alias LensHelpItem { [1]: LensKeymapActionId|string[], [2]: string, [3]: fun(), [4]: string[]|nil } [4] is the modes, default { "n" }

---@class LensHelpSection
---@field name string
---@field items { keys: string[], desc: string, fn: fun(), mode: string[] }[]
---@field hidden? boolean

---@class LensHelpBlock
---@field lines string[]
---@field hls LensHighlight[][]
---@field width integer

---@type table<integer, LensHelpSection[]>
local buffers = {}

---@param buf integer
---@return LensHelpSection[]
local function sections(buf)
	if not buffers[buf] then
		buffers[buf] = {}
		vim.api.nvim_create_autocmd("BufWipeout", {
			buffer = buf,
			once = true,
			callback = function()
				buffers[buf] = nil
			end,
		})
	end

	return buffers[buf]
end

---@param buf integer
---@param section LensHelpSection
local function unmap(buf, section)
	for _, item in ipairs(section.items) do
		for _, key in ipairs(item.keys) do
			pcall(vim.keymap.del, item.mode, key, { buffer = buf })
		end
	end
end

---@param section LensHelpSection
---@return LensHelpBlock|nil
local function block(section)
	local items = vim.tbl_filter(function(item)
		return #item.keys > 0
	end, section.items)
	if #items == 0 then
		return nil
	end

	local key_width, desc_width = 0, 0
	for _, item in ipairs(items) do
		key_width = math.max(key_width, util.width(table.concat(item.keys, " ")))
		desc_width = math.max(desc_width, util.width(item.desc))
	end

	local width = key_width + util.width(ARROW) + desc_width
	local title = section.name:upper()
	local pad = math.floor((width - #title) / 2)
	local out = {
		lines = { string.rep(" ", pad) .. title },
		hls = { { { line = 0, col = pad, end_col = pad + #title, group = "LensMuted" } } },
		width = width,
	}

	for _, item in ipairs(items) do
		local keys = table.concat(item.keys, " ")
		local key = string.rep(" ", key_width - util.width(keys)) .. keys
		out.lines[#out.lines + 1] = key .. ARROW .. item.desc
		out.hls[#out.lines] = {
			{ line = 0, col = #key - #keys, end_col = #key, group = "LensAccent" },
			{ line = 0, col = #key, end_col = #key + #ARROW, group = "LensMuted" },
		}
	end

	return out
end

---@param buf integer
---@param name string
---@param items LensHelpItem[]
---@param opts? { hidden?: boolean }
function M.register(buf, name, items, opts)
	local list = sections(buf)

	local index = #list + 1
	for i, old in ipairs(list) do
		if old.name == name then
			unmap(buf, old)
			index = i
			break
		end
	end
	local section = { name = name, items = {}, hidden = (opts or {}).hidden }
	for _, item in ipairs(items) do
		local keys = item[1]
		if type(keys) ~= "table" then
			keys = keymaps.resolve(keys) or {}
		end

		local mode = item[4] or { "n" }
		section.items[#section.items + 1] = { keys = keys, desc = item[2], fn = item[3], mode = mode }
		for _, key in ipairs(keys) do
			vim.keymap.set(
				mode,
				key,
				item[3],
				{ buffer = buf, nowait = true, silent = true, desc = "Lens: " .. item[2] }
			)
		end
	end

	list[index] = section
end

---@param buf? integer
function M.show(buf)
	buf = buf or vim.api.nvim_get_current_buf()

	local blocks, close = {}, { "q", "<Esc>" }
	for _, section in ipairs(buffers[buf] or {}) do
		if not section.hidden then
			blocks[#blocks + 1] = block(section)
		end
		for _, item in ipairs(section.items) do
			if item.fn == M.show then
				vim.list_extend(close, item.keys)
			end
		end
	end

	if #blocks == 1 then
		table.remove(blocks[1].lines, 1)
		table.remove(blocks[1].hls, 1)
	end

	local beside = #GAP * (#blocks - 1)
	local stacked = 0
	for _, b in ipairs(blocks) do
		beside = beside + b.width
		stacked = math.max(stacked, b.width)
	end
	local side = beside <= vim.o.columns - 6

	local lines, hls = {}, {}
	local top, left = 0, 1
	for _, b in ipairs(blocks) do
		for i, text in ipairs(b.lines) do
			local row = top + i
			local before = lines[row] or ""
			before = before .. string.rep(" ", left - util.width(before))
			lines[row] = before .. text
			for _, h in ipairs(b.hls[i] or {}) do
				hls[#hls + 1] =
					{ line = row - 1, col = #before + h.col, end_col = #before + h.end_col, group = h.group }
			end
		end

		if side then
			left = left + b.width + #GAP
		else
			top = top + #b.lines + 1
			lines[top] = ""
		end
	end

	local help = window.buffer({ wipe = true })
	util.set(help, vim.api.nvim_create_namespace("lens.help"), lines, hls)

	local width = (side and beside or stacked) + 2
	local height = math.min(#lines, vim.o.lines - 4)
	local win = window.open(help, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2) - 1,
		col = math.floor((vim.o.columns - width) / 2),
		border = "rounded",
		style = "minimal",
		title = " Keys ",
		title_pos = "center",
		zindex = 100,
	})
	vim.api.nvim_set_current_win(win)

	for _, key in ipairs(close) do
		vim.keymap.set("n", key, function()
			vim.api.nvim_win_close(win, true)
		end, { buffer = help, nowait = true })
	end
end

return M
