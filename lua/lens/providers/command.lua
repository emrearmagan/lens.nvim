-- Logs printed by any command.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       command = {
--         ---@type LensCommandSource
--         api = {
--           cmd = { "kubectl", "logs", "deploy/api", "--tail", "2000" },
--           -- follow = { "kubectl", "logs", "-f", "deploy/api", "--tail", "0" }, -- streams new lines
--           -- cmd = { "sh", "-c", "kubectl logs deploy/api | grep -v health" }, -- a shell for pipes
--           -- cwd = "~/app",
--           -- env = { KUBECONFIG = "~/.kube/dev" },
--         },
--       },
--     },
--   })

local languages = require("lens.core.languages")
local parse = require("lens.core.logs.parse")
local process = require("lens.core.process")
local search = require("lens.core.logs.search")
local transformers = require("lens.transformers")
local util = require("lens.core.util")

---@class LensCommandSource : LensLocalSource
---@field cmd string[] The command and its arguments
---@field follow? string[] A command that streams new lines
---@field cwd? string
---@field env? table<string, string>

local M = { languages = { languages.kql } }

---@param lines string[]
---@param source LensCommandSource
---@return LensRecord[]
local function to_records(lines, source)
	return transformers.run(parse.lines(lines), source.transform, source)
end

---@param source LensCommandSource
---@param on_done fun(err: string|nil, records: LensRecord[]|nil)
---@return fun()|nil cancel
local function read(source, on_done)
	if not source.cmd then
		vim.schedule(function()
			on_done("the source needs `cmd`")
		end)
		return nil
	end

	return process.run(source.cmd, { cwd = source.cwd, env = source.env }, function(err, stdout, stderr)
		local max = source.max_lines or 5000
		local lines = vim.list_extend(util.lines(stdout, max), util.lines(stderr, max))
		if err and #lines == 0 then
			return on_done(err)
		end

		on_done(nil, to_records(lines, source))
	end)
end

---@param source LensCommandSource
---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
---@return fun()|nil cancel
function M.search(source, req, on_done)
	return read(source, function(err, records)
		if not records then
			return on_done(err)
		end
		local result, serr = search.run(records, req)
		on_done(serr, result)
	end)
end

---@param source LensCommandSource
---@param req LensRequest
---@param step integer
---@param on_done fun(err: string|nil, buckets: LensBucket[]|nil)
---@return fun()|nil cancel
function M.histogram(source, req, step, on_done)
	return read(source, function(err, records)
		if not records then
			return on_done(err)
		end
		local buckets, serr = search.histogram(records, req, step)
		on_done(serr, buckets)
	end)
end

---@param source LensCommandSource
---@param req LensRequest
---@param on_records fun(records: LensRecord[])
---@param on_exit fun(code: integer, err: string|nil)
---@return fun()|nil stop
function M.follow(source, req, on_records, on_exit)
	if not source.follow then
		return nil
	end

	return process.stream(source.follow, { cwd = source.cwd, env = source.env }, function(lines)
		on_records(search.filter(to_records(lines, source), req) or {})
	end, on_exit)
end

return M
