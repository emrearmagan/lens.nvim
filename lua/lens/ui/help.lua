local util = require("lens.ui.util")

local M = {}

local ARROW = " → "
local GAP = "    "

---@class LensHelpItem
---@field keys string[]
---@field desc string
---@field fn fun()

---@class LensHelpSection
---@field name string
---@field items LensHelpItem[]

---@class LensHelpBlock
---@field lines string[]
---@field hls LensHighlight[][] Per line, cols from the line start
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
			pcall(vim.keymap.del, "n", key, { buffer = buf })
		end
	end
end

---The section name centered over its keys, like "   <Tab> → Next view".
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

---Maps the keys and lists them under `name` in the help. Registering a section again replaces it.
---@param buf integer
---@param name string
---@param items LensHelpItem[]
function M.register(buf, name, items)
	local list = sections(buf)

	local index = #list + 1
	for i, old in ipairs(list) do
		if old.name == name then
			unmap(buf, old)
			index = i
			break
		end
	end
	list[index] = { name = name, items = items }

	for _, item in ipairs(items) do
		for _, key in ipairs(item.keys) do
			vim.keymap.set(
				"n",
				key,
				item.fn,
				{ buffer = buf, nowait = true, silent = true, desc = "Lens: " .. item.desc }
			)
		end
	end
end

---The keys of a buffer in a float, sections side by side when they fit.
---@param buf? integer
function M.show(buf)
	buf = buf or vim.api.nvim_get_current_buf()

	local blocks, close = {}, { "q", "<Esc>" }
	for _, section in ipairs(buffers[buf] or {}) do
		blocks[#blocks + 1] = block(section)
		for _, item in ipairs(section.items) do
			if item.fn == M.show then
				vim.list_extend(close, item.keys)
			end
		end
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

	local help = vim.api.nvim_create_buf(false, true)
	vim.bo[help].bufhidden = "wipe"
	util.set(help, vim.api.nvim_create_namespace("lens.help"), lines, hls)

	local width = (side and beside or stacked) + 2
	local height = math.min(#lines, vim.o.lines - 4)
	local win = vim.api.nvim_open_win(help, true, {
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

	for _, key in ipairs(close) do
		vim.keymap.set("n", key, function()
			vim.api.nvim_win_close(win, true)
		end, { buffer = help, nowait = true })
	end
end

return M
