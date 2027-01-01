-- Requests that belong together
--
-- Usage:
--   local scope = requests.new()
--   scope.run(start, on_done)     start(done) sends a request and returns its cancel
--   scope.all(starts, on_done)    several at once, on_done(err, results) once all are in or one failed
--   scope.cancel()                stops what's running, their on_done never comes, the scope stays usable

local M = {}

---Sends a request, calls done once and returns its cancel.
---@alias LensRequestStart fun(done: fun(err: string|nil, result: any)): fun()|nil

---@class LensRequests
---@field run fun(start: LensRequestStart, on_done: fun(err: string|nil, result: any))
---@field all fun(starts: LensRequestStart[], on_done: fun(err: string|nil, results: any[]|nil))
---@field cancel fun()

---@return LensRequests
function M.new()
	local scope = {}
	---@type table<table, fun()>
	local running = {}
	local generation = 0

	function scope.run(start, on_done)
		local gen = generation
		local key = {}
		local finished = false
		local cancel = start(function(err, result)
			if finished or gen ~= generation then
				return
			end
			finished = true
			running[key] = nil
			on_done(err, result)
		end)
		if cancel and not finished then
			running[key] = cancel
		end
	end

	function scope.all(starts, on_done)
		local results = {}
		local left = #starts
		local failed = false
		if left == 0 then
			return on_done(nil, results)
		end

		for i, start in ipairs(starts) do
			scope.run(start, function(err, result)
				if failed then
					return
				elseif err then
					failed = true
					return on_done(err)
				end
				results[i] = result
				left = left - 1
				if left == 0 then
					on_done(nil, results)
				end
			end)
		end
	end

	function scope.cancel()
		generation = generation + 1
		for _, cancel in pairs(running) do
			pcall(cancel)
		end
		running = {}
	end

	return scope
end

return M
