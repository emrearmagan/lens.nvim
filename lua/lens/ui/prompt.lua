local M = {}

---@class LensPromptOpts
---@field prompt string
---@field default string
---@field on_submit fun(text: string)
---@field complete? fun(arglead: string, before: string): string[]

---@type LensPromptOpts|nil
local active

local function snacks()
	local ok, Snacks = pcall(require, "snacks")
	return ok and Snacks.config.input and Snacks.config.input.enabled
end

---Completion entry point for snacks input. Snacks only passes the word under the cursor, so read the line.
---@param arglead string
---@return string[]
function M.complete(arglead)
	if not active then
		return {}
	end

	local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
	return active.complete(arglead, before)
end

---vim.ui.input, except with `complete` and no snacks input. Plain input() replaces the whole text
---on Tab, so that case goes through the cmdline as a short-lived user command.
---@param opts LensPromptOpts
function M.open(opts)
	if not opts.complete or snacks() then
		active = opts
		vim.ui.input({
			prompt = opts.prompt,
			default = opts.default,
			completion = opts.complete and "customlist,v:lua.require'lens.ui.prompt'.complete" or nil,
		}, function(text)
			active = nil
			if text then
				opts.on_submit(text)
			end
		end)
		return
	end

	local name = "Lens" .. opts.prompt:gsub("%W", "")
	local function cleanup()
		pcall(vim.api.nvim_del_user_command, name)
	end

	cleanup()
	vim.api.nvim_create_user_command(name, function(cmd)
		cleanup()
		opts.on_submit(cmd.args)
	end, {
		nargs = "*",
		complete = function(arglead, line, pos)
			local before = line:sub(1, pos):gsub("^%s*" .. name .. "%s?", "")
			return opts.complete(arglead, before)
		end,
	})
	vim.api.nvim_create_autocmd("CmdlineLeave", {
		once = true,
		callback = function()
			vim.schedule(cleanup)
		end,
	})

	local text = ":" .. name .. " " .. opts.default:gsub("<", "<lt>")
	vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(text, true, true, true), "n", false)
end

return M
