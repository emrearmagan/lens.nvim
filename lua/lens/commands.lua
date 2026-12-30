local config = require("lens.config")
local statusline = require("lens.ui.statusline")
local util = require("lens.core.util")

local M = {}

---@class LensCommand
---@field name string
---@field run fun(args: string[])
---@field complete? fun(arglead: string, typed: string): string[]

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

---@param arglead string
---@param typed string
---@return string[]
local function complete_open(arglead, typed)
	local name, rest = typed:match("^(%S+)%s+(.*)$")
	if not name then
		local names = vim.tbl_map(function(source)
			return source.name
		end, config.sources)
		return util.prefixed(names, arglead)
	end

	local source = config.source(name)
	if not source then
		return {}
	end

	-- Neovim only replaces the last word, so "All l" completes to "logs", not "All logs".
	local views = vim.tbl_map(function(view)
		return view.name
	end, source.views)
	return vim.tbl_map(function(view)
		return view:sub(#rest - #arglead + 1)
	end, util.prefixed(views, rest))
end

register({
	name = "open",
	run = function(args)
		require("lens").open({ source = args[1], view = args[2] and table.concat(args, " ", 2) or nil })
	end,
	complete = complete_open,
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
		return statusline.notify("Unknown command: " .. args[1], vim.log.levels.ERROR)
	end

	command.run(vim.list_slice(args, 2))
end

---@param arglead string
---@param cmdline string
---@param cursorpos integer
---@return string[]
local function complete(arglead, cmdline, cursorpos)
	local words = vim.split(vim.trim(cmdline:sub(1, cursorpos)), "%s+")
	if #words == 1 or (#words == 2 and arglead ~= "") then
		local names = vim.tbl_map(function(command)
			return command.name
		end, commands)
		return util.prefixed(names, arglead)
	end

	local command = find(words[2])
	if not (command and command.complete) then
		return {}
	end

	return command.complete(arglead, cmdline:sub(1, cursorpos):match("^%s*%S+%s+%S+%s+(.*)$") or "")
end

function M.setup()
	vim.api.nvim_create_user_command("Lens", function(opts)
		run(opts.fargs)
	end, { desc = "Open Lens or run a command", nargs = "*", complete = complete })
end

return M
