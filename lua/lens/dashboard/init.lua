local controller = require("lens.dashboard.controller")
local keymaps = require("lens.dashboard.keymaps")
local results = require("lens.dashboard.render.results")
local state = require("lens.dashboard.state")
local statusline = require("lens.dashboard.statusline")
local util = require("lens.ui.util")
local window = require("lens.ui.window")

local M = {}

local ns = vim.api.nvim_create_namespace("lens")
local augroup = vim.api.nvim_create_augroup("lens.dashboard", { clear = true })

---@return boolean
local function is_open()
	return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function render()
	local out = results.render(state.view, vim.api.nvim_win_get_width(state.win))
	util.set(state.buf, ns, out.lines, out.hls)
	statusline.refresh()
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
			-- The window can be gone before the scheduled close runs.
			if is_open() then
				render()
			end
		end,
	})
end

---@param view LensView
function M.show(view)
	local previous = state.view
	state.view = view
	if not previous or previous.source ~= view.source then
		keymaps.bind(state.buf, view.source)
	end

	render()
end

---@param opts? { source?: string, view?: string }
function M.open(opts)
	local view = controller.from_opts(opts or {})
	if not view then
		return
	end

	if is_open() then
		vim.api.nvim_set_current_win(state.win)
	else
		open_tab()
	end

	M.show(view)
end

function M.close()
	if not state.tabpage then
		return
	end

	vim.api.nvim_clear_autocmds({ group = augroup })
	if vim.api.nvim_tabpage_is_valid(state.tabpage) then
		if #vim.api.nvim_list_tabpages() == 1 then
			vim.cmd("tabnew")
		end
		vim.cmd.tabclose({ range = { vim.api.nvim_tabpage_get_number(state.tabpage) }, bang = true })
	end

	state.reset()
end

return M
