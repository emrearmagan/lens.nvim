local requests = require("lens.core.requests")

describe("requests", function()
	-- A request that finishes when the test says so.
	local function pending()
		local req = { cancelled = false }
		function req.start(done)
			req.done = done
			return function()
				req.cancelled = true
			end
		end
		return req
	end

	it("runs requests at once and keeps their order", function()
		local scope = requests.new()
		local a = pending()
		local b = pending()
		local got
		scope.all({ a.start, b.start }, function(err, results)
			got = { err = err, results = results }
		end)
		b.done(nil, "b")
		assert.is_nil(got)
		a.done(nil, "a")
		assert.are.same({ results = { "a", "b" } }, got)
	end)

	it("reports the first error once", function()
		local scope = requests.new()
		local a = pending()
		local b = pending()
		local errors = {}
		scope.all({ a.start, b.start }, function(err)
			errors[#errors + 1] = err
		end)
		a.done("boom")
		b.done("late")
		assert.are.same({ "boom" }, errors)
	end)

	it("cancels what's running and keeps working", function()
		local scope = requests.new()
		local old = pending()
		local new = pending()
		local got = {}
		local function collect(_, result)
			got[#got + 1] = result
		end
		scope.run(old.start, collect)
		scope.cancel()
		scope.run(new.start, collect)
		old.done(nil, "old")
		new.done(nil, "new")
		assert.is_true(old.cancelled)
		assert.are.same({ "new" }, got)
	end)
end)
