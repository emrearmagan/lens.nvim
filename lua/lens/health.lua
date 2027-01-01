local config = require("lens.config")
local keymaps = require("lens.core.keymaps")
local providers = require("lens.providers")
local transformers = require("lens.transformers")

local M = {}

---@param bin string
---@param why string
local function check_executable(bin, why)
	if vim.fn.executable(bin) == 1 then
		vim.health.ok(bin .. " found")
	else
		vim.health.warn(bin .. " not found, " .. why)
	end
end

---@param steps any
---@return string|nil
local function transform_problem(steps)
	if type(steps) ~= "table" then
		return "transform takes a list of steps"
	end

	for _, step in ipairs(steps) do
		if type(step) == "table" and not transformers.get(step[1]) then
			return "unknown transform " .. tostring(step[1])
		end
	end
end

---@param group any
---@return boolean
local function all_named(group)
	if type(group) ~= "table" then
		return false
	end

	for name, source in pairs(group) do
		if type(name) ~= "string" or type(source) ~= "table" then
			return false
		end
	end

	return true
end

---@param kind string
---@param name string
---@param source table
---@param owners table<string, string> The source that took each name first
local function check_source(kind, name, source, owners)
	local label = kind .. "." .. name
	local problems = {}

	local provider = providers.get(kind)
	if not provider then
		problems[#problems + 1] = "unknown type " .. kind
	elseif source.transport and source.transport ~= provider.transport then
		problems[#problems + 1] = kind .. " can't use transport " .. tostring(source.transport)
	end

	local oauth = source.oauth or {}
	if source.auth_method == "oauth" and not oauth.client_id then
		problems[#problems + 1] = "auth_method oauth needs oauth.client_id"
	end

	local transform = source.transform and transform_problem(source.transform)
	if transform then
		problems[#problems + 1] = transform
	end

	for _, view in ipairs(source.views or {}) do
		if not view.name then
			problems[#problems + 1] = "every view needs a name"
			break
		end
	end

	if owners[name] then
		problems[#problems + 1] = "the name is also used by " .. owners[name]
	end
	owners[name] = label

	if #problems == 0 then
		vim.health.ok(label)
	else
		vim.health.error(label .. ": " .. table.concat(problems, ", "))
	end
end

local function check_sources()
	local sources = config.options.sources
	local kinds = vim.tbl_keys(sources)
	table.sort(kinds)

	if #kinds == 0 then
		vim.health.info("No sources, :Lens opens a demo")
		return
	end

	local owners = {}
	for _, kind in ipairs(kinds) do
		local group = sources[kind]
		if all_named(group) then
			local names = vim.tbl_keys(group)
			table.sort(names)
			for _, name in ipairs(names) do
				check_source(kind, name, group[name], owners)
			end
		else
			vim.health.error(string.format("sources.%s: name each source, like %s = { prod = { ... } }", kind, kind))
		end
	end
end

function M.check()
	vim.health.start("Requirements")
	if vim.fn.has("nvim-0.10") == 1 then
		vim.health.ok("Neovim 0.10+")
	else
		vim.health.error("Lens needs Neovim 0.10 or newer")
	end

	check_executable("curl", "needed for HTTP sources")
	if config.options.sources.docker then
		check_executable("docker", "needed for docker sources")
	end

	vim.health.start("Sources")
	check_sources()

	vim.health.start("Keymaps")
	local conflicts = keymaps.validate()
	if #conflicts == 0 then
		vim.health.ok("No key is bound twice")
	end

	for _, conflict in ipairs(conflicts) do
		vim.health.warn(conflict)
	end

	vim.health.start("Panels")
	for _, name in ipairs({ "fields", "inspector" }) do
		local width = config.options.ui[name].width
		if type(width) == "number" and width > 0 and width < 1 then
			vim.health.ok(string.format("ui.%s.width %s", name, width))
		else
			vim.health.error(string.format("ui.%s.width is a share of the window, between 0 and 1", name))
		end
	end
end

return M
