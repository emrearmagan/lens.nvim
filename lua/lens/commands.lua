local config = require("lens.config")
local statusline = require("lens.ui.statusline")
local util = require("lens.core.util")

local M = {}

---@class LensCommand
---@field name string
---@field run fun(args: string[])
---@field complete? fun(arglead: string): string[]

---@type LensCommand[]
local commands = {}

---@param command LensCommand
local function register(command)
	table.insert(commands, command)
end

---@param name string
---@return LensCommand|nil
local function find(name)
	for _, command in ipairs(commands) do
		if command.name == name then
			return command
		end
	end
end

register({
	name = "open",
	run = function(args)
		require("lens").open(args[1])
	end,
	complete = function(arglead)
		local names = vim.tbl_map(function(source)
			return source.name
		end, config.sources)
		return util.prefixed(names, arglead)
	end,
})

register({
	name = "auth",
	run = function(args)
		local source = config.source(args[1]) --[[@as LensHttpSource|nil]]
		if not (source and source.auth and source.auth.type == "oauth") then
			return statusline.notify("Not an OAuth source: " .. tostring(args[1]), "error")
		end
		statusline.notify("Signing in to " .. source.name .. " in your browser")
		require("lens.core.oauth").login(source, function(code)
			pcall(vim.fn.setreg, "+", code)
			statusline.notify("Enter code " .. code .. " in your browser, it's copied")
		end, function(err)
			statusline.notify(err or ("Signed in to " .. source.name), err and "error" or nil)
		end)
	end,
	complete = function(arglead)
		local names = {}
		local sources = config.sources --[[@as LensHttpSource[] ]]
		for _, source in ipairs(sources) do
			if source.auth and source.auth.type == "oauth" then
				names[#names + 1] = source.name
			end
		end
		return util.prefixed(names, arglead)
	end,
})

register({
	name = "clear",
	run = function()
		require("lens.core.storage").clear()
		require("lens.core.logger").clear()
		statusline.notify("Cleared the query history, the last used source, sign-ins and the log")
	end,
})

register({
	name = "logs",
	run = function()
		local path = require("lens.core.logger").path
		if not vim.uv.fs_stat(path) then
			return statusline.notify("Nothing logged yet, the log needs Neovim 0.13")
		end
		vim.cmd("tabedit " .. vim.fn.fnameescape(path))
	end,
})

register({
	name = "close",
	run = function()
		require("lens").close()
	end,
})

---@param args string[]
local function run(args)
	if #args == 0 then
		return require("lens").open()
	end

	local command = find(args[1])
	if not command then
		return statusline.notify("Unknown command: " .. args[1], "error")
	end

	command.run(vim.list_slice(args, 2))
end

---@param arglead string
---@param cmdline string
---@param cursorpos integer
---@return string[]
local function complete(arglead, cmdline, cursorpos)
	local words = vim.split(vim.trim(cmdline:sub(1, cursorpos)), "%s+")
	local position = arglead == "" and #words + 1 or #words
	if position == 2 then
		local names = vim.tbl_map(function(command)
			return command.name
		end, commands)
		return util.prefixed(names, arglead)
	end

	local command = position == 3 and find(words[2])
	if not (command and command.complete) then
		return {}
	end

	return command.complete(arglead)
end

function M.setup()
	vim.api.nvim_create_user_command("Lens", function(opts)
		run(opts.fargs)
	end, { desc = "Open Lens or run a command", nargs = "*", complete = complete })
end

return M
