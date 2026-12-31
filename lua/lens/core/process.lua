-- Run commands.
--
-- Usage:
--   process.run(cmd, opts, on_done)                run once, get stdout and stderr
--   process.stream(cmd, opts, on_lines, on_exit)   read lines as they come

local M = {}

---@param cmd string[]
---@param stderr string
---@param code integer
---@return string
local function failure(cmd, stderr, code)
	stderr = vim.trim(stderr)
	return stderr ~= "" and stderr or string.format("%s exited with code %d", cmd[1], code)
end

---Drops the "file:line: " Lua puts in front.
---@param err any
---@return string
local function start_error(err)
	return (tostring(err):gsub("^.-: ", ""))
end

---@param cmd string[]
---@param opts { cwd?: string, env?: table<string, string>, stdin?: string }
---@param on_done fun(err: string|nil, stdout: string, stderr: string) err is set when it fails to start or exits non-zero
---@return fun() cancel
function M.run(cmd, opts, on_done)
	local done = false
	local sys_opts = { text = true, cwd = opts.cwd, env = opts.env, stdin = opts.stdin }
	local ok, proc = pcall(vim.system, cmd, sys_opts, function(out)
		vim.schedule(function()
			if done then
				return
			end
			done = true
			on_done(out.code ~= 0 and failure(cmd, out.stderr, out.code) or nil, out.stdout, out.stderr)
		end)
	end)
	if not ok then
		vim.schedule(function()
			on_done(start_error(proc), "", "")
		end)
		return function() end
	end
	return function()
		done = true
		pcall(proc.kill, proc, 15)
	end
end

---@param cmd string[]
---@param opts { cwd?: string, env?: table<string, string>, stdin?: boolean } stdin keeps a pipe open until it stops
---@param on_lines fun(lines: string[], stream: "stdout"|"stderr")
---@param on_exit fun(code: integer, err: string|nil)
---@return fun() stop
function M.stream(cmd, opts, on_lines, on_exit)
	local stopped = false
	local tails = {}
	local last_err = ""
	local function reader(stream)
		tails[stream] = ""
		return function(_, data)
			if stopped then
				return
			end
			local lines
			if data then
				local chunk = tails[stream] .. data
				lines = vim.split(chunk, "\n", { plain = true })
				tails[stream] = table.remove(lines)
			elseif tails[stream] ~= "" then
				lines = { tails[stream] }
				tails[stream] = ""
			end
			if lines and #lines > 0 then
				if stream == "stderr" then
					last_err = lines[#lines]
				end
				vim.schedule(function()
					if not stopped then
						on_lines(lines, stream)
					end
				end)
			end
		end
	end
	local ok, proc = pcall(vim.system, cmd, {
		text = true,
		cwd = opts.cwd,
		env = opts.env,
		stdin = opts.stdin,
		stdout = reader("stdout"),
		stderr = reader("stderr"),
	}, function(out)
		vim.schedule(function()
			if not stopped then
				on_exit(out.code, out.code ~= 0 and failure(cmd, last_err, out.code) or nil)
			end
		end)
	end)
	if not ok then
		vim.schedule(function()
			on_exit(-1, start_error(proc))
		end)
		return function() end
	end
	return function()
		stopped = true
		pcall(proc.kill, proc, 15)
	end
end

return M
