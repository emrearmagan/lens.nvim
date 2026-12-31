local keymaps = require("lens.core.keymaps")

local M = {}

local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local GROUPS = { success = "LensFooterSuccess", warn = "LensFooterWarn", error = "LensFooterError" }
local LEVELS = { warn = vim.log.levels.WARN, error = vim.log.levels.ERROR }

---@alias LensSegment { [1]: string, [2]?: string }

---@class LensStatuslineOptions
---@field render fun(win: integer): (string, string)
---@field busy? fun(): boolean
---@field on_tick? fun()

---@class LensStatusline
---@field options LensStatuslineOptions
---@field expression string
---@field wins table<integer, true>
---@field notice { text: string, group: string, token: integer }
---@field timer? uv.uv_timer_t
local Statusline = {}
Statusline.__index = Statusline

---@type LensStatusline[]
local instances = {}
local frame = 1
local lualine_paused = false

---@return LensStatusline|nil
local function current()
	local tabpage = vim.api.nvim_get_current_tabpage()
	for _, s in ipairs(instances) do
		for win in pairs(s.wins) do
			if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == tabpage then
				return s
			end
		end
	end
end

---@param s LensStatusline
---@param win integer
local function set(s, win)
	if vim.api.nvim_win_is_valid(win) then
		vim.api.nvim_set_option_value("statusline", s.expression, { win = win, scope = "local" })
	end
end

-- lualine overwrites window statuslines, so it sleeps while a Lens statusline is in front.
local function sync_lualine()
	local lualine = package.loaded["lualine"]
	local pause = current() ~= nil
	if not lualine or pause == lualine_paused then
		return
	end

	lualine_paused = pause
	-- hide can change laststatus, keep the user's.
	local laststatus = vim.o.laststatus
	pcall(lualine.hide, { place = { "statusline" }, unhide = not pause })
	if not pause then
		return
	end

	vim.o.laststatus = laststatus
	for _, s in ipairs(instances) do
		for win in pairs(s.wins) do
			set(s, win)
		end
	end
end

---@param segments LensSegment[]
---@param sep? string
---@return string
function M.format(segments, sep)
	local parts = {}
	for _, seg in ipairs(segments) do
		local text = seg[1]:gsub("[\r\n]+", " "):gsub("%%", "%%%%")
		parts[#parts + 1] = "%#" .. (seg[2] or "LensFooterMuted") .. "#" .. text .. "%#LensFooterMuted#"
	end

	return table.concat(parts, sep or "   ")
end

---@return string|nil
function M.help()
	local keys = keymaps.resolve("ui.help")
	return keys and M.format({ { keys[1], "LensFooter" }, { "help" } }, " ")
end

---@return string
function M.spinner()
	return SPINNER[frame]
end

---@param options LensStatuslineOptions
---@return LensStatusline
function M.new(options)
	local id = #instances + 1
	local s = setmetatable({
		options = options,
		expression = "%!v:lua.require'lens.ui.statusline'.render(" .. id .. ")",
		wins = {},
		notice = { text = "", group = "LensFooterMuted", token = 0 },
	}, Statusline)
	instances[id] = s

	return s
end

---@param win integer
function Statusline:attach(win)
	self.wins[win] = true
	set(self, win)
	sync_lualine()
end

function Statusline:refresh()
	vim.cmd("redrawstatus!")

	local busy = self.options.busy
	if self.timer or not (busy and busy()) then
		return
	end

	self.timer = assert(vim.uv.new_timer())
	self.timer:start(
		80,
		80,
		vim.schedule_wrap(function()
			frame = frame % #SPINNER + 1
			if not busy() and self.timer then
				self.timer:stop()
				self.timer:close()
				self.timer = nil
			elseif self.options.on_tick then
				self.options.on_tick()
			end
			vim.cmd("redrawstatus!")
		end)
	)
end

---@param text string
---@param level? "success"|"warn"|"error"
function M.notify(text, level)
	local s = current()
	if not s then
		return vim.notify(text, LEVELS[level] or vim.log.levels.INFO, { title = "Lens" })
	end

	local notice = s.notice
	notice.token = notice.token + 1
	notice.text, notice.group = text, GROUPS[level] or "LensFooterActive"
	local token = notice.token
	vim.cmd("redrawstatus!")

	vim.defer_fn(function()
		if notice.token == token then
			notice.text = ""
			vim.cmd("redrawstatus!")
		end
	end, level == "error" and 6000 or 3000)
end

---@param id integer
---@return string
function M.render(id)
	local s = instances[id]
	local win = tonumber(vim.g.statusline_winid) or vim.api.nvim_get_current_win()
	local left, right = s.options.render(win)

	local front = {}
	if s.options.busy and s.options.busy() then
		front[#front + 1] = { M.spinner() .. " loading", "LensFooterActive" }
	end
	if s.notice.text ~= "" then
		front[#front + 1] = { s.notice.text, s.notice.group }
	end
	if #front > 0 then
		right = right == "" and M.format(front) or (M.format(front) .. "   " .. right)
	end

	return "%#LensFooterMuted# " .. left .. "%=" .. right .. " "
end

local group = vim.api.nvim_create_augroup("LensStatusline", { clear = true })
vim.api.nvim_create_autocmd("TabEnter", { group = group, callback = sync_lualine })
vim.api.nvim_create_autocmd("WinClosed", {
	group = group,
	callback = function(ev)
		local win = tonumber(ev.match) --[[@as integer]]
		for _, s in ipairs(instances) do
			s.wins[win] = nil
		end
		vim.schedule(sync_lualine)
	end,
})

return M
