local bar = require("lens.ui.statusline")
local config = require("lens.config")
local controller = require("lens.dashboard.controller")
local keymaps = require("lens.dashboard.keymaps")
local results = require("lens.dashboard.render.results")
local state = require("lens.dashboard.state")
local statusline = require("lens.dashboard.statusline")
local storage = require("lens.core.storage")
local util = require("lens.ui.util")
local window = require("lens.ui.window")

local M = {}

local ns = vim.api.nvim_create_namespace("lens")
local augroup = vim.api.nvim_create_augroup("lens.dashboard", { clear = true })
local LAST_SOURCE = "last_source.json"

---@return boolean
local function is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function open_tab()
	state.buf = window.buffer({ name = "lens://results", filetype = "lens-results", wipe = true })
	vim.cmd("tab sbuffer " .. state.buf)
	state.tabpage = vim.api.nvim_get_current_tabpage()
	state.win = vim.api.nvim_get_current_win()

	window.options(state.win, {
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
		winfixbuf = true,
		winbar = "",
		fillchars = "eob: ",
	})
	statusline.attach(state.win)

	vim.api.nvim_create_autocmd("WinClosed", {
		group = augroup,
		pattern = tostring(state.win),
		once = true,
		callback = vim.schedule_wrap(M.close),
	})
	vim.api.nvim_create_autocmd({ "VimResized", "WinResized" }, {
		group = augroup,
		callback = function()
			M.render()
		end,
	})
	vim.api.nvim_create_autocmd("CursorMoved", {
		group = augroup,
		buffer = state.buf,
		callback = function()
			-- The cursor line hides a visual selection of bars.
			local cursorline = vim.fn.line(".") ~= state.histogram_line
			if vim.wo[state.win].cursorline ~= cursorline then
				vim.wo[state.win].cursorline = cursorline
			end
			controller.refresh_inspector()
			statusline.refresh()
		end,
	})
end

function M.render()
	if not is_open() then
		return
	end

	local out = results.render({
		view = state.view,
		source = state.source,
		language = controller.language(),
		range = controller.range(),
		result = state.result,
		histogram = state.histogram,
		width = vim.api.nvim_win_get_width(state.win),
		height = vim.api.nvim_win_get_height(state.win),
	})
	util.set(state.buf, ns, out.lines, out.hls)
	state.first = out.first
	state.histogram_line = out.histogram_line
	if out.first and vim.api.nvim_win_get_cursor(state.win)[1] < out.first then
		vim.api.nvim_win_set_cursor(state.win, { out.first, 0 })
	end
	controller.refresh_inspector()
	controller.refresh_fields()
	statusline.refresh()
end

---@param source LensSource
---@param view? LensViewConfig
function M.show(source, view)
	if source ~= state.source then
		keymaps.bind(state.buf, source)
		storage.write(LAST_SOURCE, source.name)
	end
	state.source = source
	state.view = view or {}
	controller.run()
end

---@param name? string Defaults to the source you used last
function M.open(name)
	local source = config.source(storage.read(LAST_SOURCE)) or config.sources[1]
	if name then
		source = config.source(name)
		if not source then
			return bar.notify("Unknown source: " .. name, "error")
		end
	end

	if is_open() then
		vim.api.nvim_set_current_win(state.win)
		if name then
			M.show(source, source.views[1])
		end
		return
	end

	open_tab()
	M.show(source, source.views[1])
	if config.options.ui.fields.open then
		controller.toggle_fields()
	end
	if config.options.ui.inspector.open then
		controller.toggle_inspector()
	end
end

function M.close()
	if not state.tabpage then
		return
	end

	vim.api.nvim_clear_autocmds({ group = augroup })
	if state.following then
		controller.toggle_follow()
	end
	if vim.api.nvim_tabpage_is_valid(state.tabpage) then
		if #vim.api.nvim_list_tabpages() == 1 then
			vim.cmd("tabnew")
		end
		vim.cmd.tabclose({ range = { vim.api.nvim_tabpage_get_number(state.tabpage) }, bang = true })
	end

	state.reset()
end

return M
