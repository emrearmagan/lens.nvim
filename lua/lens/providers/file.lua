-- Log files, read with `tail`.
--
-- Example:
--   require("lens").setup({
--     sources = {
--       file = {
--         ---@type LensFileSource
--         app = {
--           path = "~/app/logs/*.log", -- a path, a glob or a list of them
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

---@class LensFileSource : LensLocalSource
---@field path string|string[] With more than one file, records get a `file` field

local M = { languages = { languages.kql } }

---@param source LensFileSource
---@return string[]
local function patterns(source)
	local path = source.path
	return type(path) == "table" and path or { path }
end

---@param source LensFileSource
---@return string[]
local function list_files(source)
	local out, seen = {}, {}
	for _, pattern in ipairs(patterns(source)) do
		for _, path in ipairs(vim.fn.glob(pattern, true, true)) do
			if not seen[path] and vim.fn.filereadable(path) == 1 then
				seen[path] = true
				out[#out + 1] = path
			end
		end
	end
	table.sort(out)
	return out
end

---@param lines string[]
---@param source LensFileSource
---@param path string
---@param many boolean
---@return LensRecord[]
local function to_records(lines, source, path, many)
	local records = parse.lines(lines)
	if many then
		local name = vim.fn.fnamemodify(path, ":t")
		for _, rec in ipairs(records) do
			rec.fields.file = name
			rec.stream = { { field = "file", value = name } }
		end
	end
	return transformers.run(records, source.transform, source)
end

---@param source LensFileSource
---@param req LensRequest
---@param on_done fun(err: string|nil, records: LensRecord[]|nil)
---@return fun()|nil cancel
local function read(source, req, on_done)
	local files = req.target and { req.target } or list_files(source)
	if #files == 0 then
		vim.schedule(function()
			on_done(
				source.path and ("No readable file matches " .. table.concat(patterns(source), ", "))
					or "the source needs `path`"
			)
		end)
		return nil
	end
	local max = source.max_lines or 5000
	local many = #files > 1
	local pending, records, cancels = #files, {}, {}
	local failed = false
	for _, path in ipairs(files) do
		cancels[#cancels + 1] = process.run({ "tail", "-n", tostring(max), path }, {}, function(err, stdout)
			if failed then
				return
			end
			if err then
				failed = true
				return on_done(err)
			end
			vim.list_extend(records, to_records(util.lines(stdout, max), source, path, many))
			pending = pending - 1
			if pending == 0 then
				on_done(nil, records)
			end
		end)
	end
	return function()
		for _, cancel in ipairs(cancels) do
			cancel()
		end
	end
end

---@param source LensFileSource
---@param _ LensRequest|nil
---@param on_done fun(err: string|nil, targets: { name: string, description?: string }[]|nil)
---@return fun()|nil cancel
function M.targets(source, _, on_done)
	vim.schedule(function()
		on_done(
			nil,
			vim.tbl_map(function(path)
				return { name = path }
			end, list_files(source))
		)
	end)
end

---@param source LensFileSource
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

---@param source LensFileSource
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

---@param source LensFileSource
---@param req LensRequest
---@param on_records fun(records: LensRecord[])
---@param on_exit fun(code: integer, err: string|nil)
---@return fun()|nil stop
function M.follow(source, req, on_records, on_exit)
	local files = req.target and { req.target } or list_files(source)
	if #files == 0 then
		return nil
	end
	local many = #files > 1
	local current = files[1]
	local cmd = { "tail", "-n", "0", "-F" }
	vim.list_extend(cmd, files)
	return process.stream(cmd, {}, function(lines, stream)
		if stream ~= "stdout" then
			return
		end
		-- tail puts "==> path <==" before lines of another file. Each file's lines are parsed
		-- together, so a stack trace stays one record.
		local records, group = {}, {}
		local function flush()
			vim.list_extend(records, to_records(group, source, current, many))
			group = {}
		end
		for _, line in ipairs(lines) do
			local header = line:match("^==> (.+) <==$")
			if header then
				flush()
				current = header
			elseif line ~= "" then
				group[#group + 1] = line
			end
		end
		flush()
		on_records(search.filter(records, req) or {})
	end, on_exit)
end

return M
