-- Container logs, read with `docker logs`.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       docker = {
--         ---@type LensDockerSource
--         api = {
--           container = "api", -- name or id, unset: pick one in Lens
--           -- path = "/var/log/nginx/error.log", -- a file inside the container instead
--           -- max_lines = 5000,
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

---@class LensDockerSource : LensLocalSource
---@field container? string Unset: pick one in Lens
---@field path? string A log file inside the container, instead of its output

local M = { languages = { languages.kql } }

---@param source LensDockerSource
---@param container string
---@param opts { tail: integer, from?: integer, to?: integer, follow?: boolean }
---@return string[]
local function logs_cmd(source, container, opts)
	local tail = tostring(opts.tail)
	local cmd
	if source.path then
		if opts.follow then
			-- Killing `docker exec` leaves tail running in the container, but it closes stdin,
			-- so `read` returns and kills it. This also works when Neovim crashes. `wait` reaps it,
			-- since PID 1 in the container may not.
			local script = string.format('tail -n %s -F "$1" & read _; kill $!; wait', tail)
			return { "docker", "exec", "-i", container, "sh", "-c", script, "sh", source.path }
		end
		return { "docker", "exec", container, "tail", "-n", tail, source.path }
	end
	cmd = { "docker", "logs", "--timestamps", "--tail", tail }
	if opts.follow then
		cmd[#cmd + 1] = "--follow"
	else
		if opts.from then
			vim.list_extend(cmd, { "--since", tostring(math.floor(opts.from / 1000)) })
		end
		if opts.to then
			vim.list_extend(cmd, { "--until", tostring(math.ceil(opts.to / 1000)) })
		end
	end
	cmd[#cmd + 1] = container
	return cmd
end

---@param lines string[]
---@param source LensDockerSource
---@param stream "stdout"|"stderr"
---@return LensRecord[]
local function to_records(lines, source, stream)
	-- docker logs puts its own timestamp first; a file inside the container has none.
	local records = parse.lines(lines, { timestamps = not source.path })
	for _, rec in ipairs(records) do
		rec.fields.stream = rec.fields.stream or stream
	end

	return transformers.run(records, source.transform, source)
end

---@param _ LensDockerSource
---@param _req LensRequest|nil
---@param on_done fun(err: string|nil, targets: { name: string, description?: string }[]|nil)
---@return fun()|nil cancel
function M.targets(_, _req, on_done)
	local cmd = { "docker", "ps", "-a", "--format", "{{json .}}" }
	return process.run(cmd, {}, function(err, stdout)
		if err then
			return on_done(err)
		end
		local out = {}
		for line in stdout:gmatch("[^\n]+") do
			local c = vim.json.decode(line)
			out[#out + 1] = { name = c.Names, description = c.Image .. ", " .. c.Status }
		end
		table.sort(out, function(a, b)
			return a.name < b.name
		end)
		on_done(nil, out)
	end)
end

---@param source LensDockerSource
---@param req LensRequest
---@param on_done fun(err: string|nil, records: LensRecord[]|nil)
---@return fun()|nil cancel
local function read(source, req, on_done)
	local name = req.target or source.container
	if not name then
		vim.schedule(function()
			on_done("No container selected")
		end)
		return nil
	end
	local max = source.max_lines or 5000
	local cmd = logs_cmd(source, name, { tail = max, from = req.range.from, to = req.range.to })

	return process.run(cmd, {}, function(err, stdout, stderr)
		if err then
			return on_done(err)
		end

		local records = to_records(util.lines(stdout, max), source, "stdout")
		on_done(nil, vim.list_extend(records, to_records(util.lines(stderr, max), source, "stderr")))
	end)
end

---@param source LensDockerSource
---@param req LensRequest
---@param on_done fun(err: string|nil, result: LensResult|nil)
---@return fun()|nil cancel
function M.search(source, req, on_done)
	return read(source, req, function(err, records)
		if not records then
			return on_done(err)
		end
		local result, serr = search.run(records, req)
		on_done(serr, result)
	end)
end

---@param source LensDockerSource
---@param req LensRequest
---@param step integer
---@param on_done fun(err: string|nil, buckets: LensBucket[]|nil)
---@return fun()|nil cancel
function M.histogram(source, req, step, on_done)
	return read(source, req, function(err, records)
		if not records then
			return on_done(err)
		end
		local buckets, serr = search.histogram(records, req, step)
		on_done(serr, buckets)
	end)
end

---@param source LensDockerSource
---@param req LensRequest
---@param on_records fun(records: LensRecord[])
---@param on_exit fun(code: integer, err: string|nil)
---@return fun()|nil stop
function M.follow(source, req, on_records, on_exit)
	local name = req.target or source.container
	if not name then
		return nil
	end

	local cmd = logs_cmd(source, name, { tail = 0, follow = true })
	return process.stream(cmd, { stdin = source.path ~= nil }, function(lines, stream)
		on_records(search.filter(to_records(lines, source, stream), req) or {})
	end, on_exit)
end

return M
