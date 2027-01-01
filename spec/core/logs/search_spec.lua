local search = require("lens.core.logs.search")

local function rec(ms, message, level)
	return { time = ms, fields = { message = message, level = level } }
end

local function req(extra)
	return vim.tbl_extend(
		"force",
		{ query = "", language = "kql", filters = {}, range = {}, sort = "desc", size = 2 },
		extra or {}
	)
end

local function messages(res)
	return vim.tbl_map(function(r)
		return r.fields.message
	end, res.records)
end

describe("search", function()
	local function recs()
		return {
			{ fields = { level = "ERROR", message = "payment provider timeout", service = "checkout", status = 504 } },
			{ fields = { level = "INFO", message = "request completed", service = "checkout", status = 200 } },
			{
				fields = {
					level = "WARN",
					message = "cache miss",
					service = "catalog",
					status = 200,
					tags = { "slow" },
				},
			},
		}
	end

	local function count(q, filters)
		local out, err = search.filter(recs(), req({ query = q, filters = filters or {} }))
		assert(out, err)
		return #out
	end

	it("filters, sorts newest first and pages", function()
		local records =
			{ rec(1000, "a", "info"), rec(3000, "c", "error"), rec(2000, "b", "error"), rec(4000, "d", "error") }
		local first = assert(search.run(records, req({ query = "level: error" })))
		assert.are.same({ "d", "c" }, messages(first))
		assert.are.equal(3, first.total)
		assert.are.equal(2, first.next)
		local second = assert(search.run(records, req({ query = "level: error", cursor = first.next })))
		assert.are.same({ "b" }, messages(second))
		assert.are.equal(nil, second.next)
	end)

	it("keeps a record without a time after the one before it", function()
		local records = { rec(2000, "next"), rec(1000, "boom"), rec(nil, "at main()") }
		local res = assert(search.run(records, req({ sort = "asc", size = 10 })))
		assert.are.same({ "boom", "at main()", "next" }, messages(res))
	end)

	it("returns query errors", function()
		local res, err = search.run({}, req({ query = "level: (" }))
		assert.are.equal(nil, res)
		assert.is_truthy(err)
	end)

	it("matches free text, fields, wildcards and ranges", function()
		assert.are.equal(3, count(""))
		assert.are.equal(1, count("timeout"))
		assert.are.equal(2, count("timeout cache"))
		assert.are.equal(1, count('"provider timeout"'))
		assert.are.equal(2, count("service: checkout"))
		assert.are.equal(3, count("service: c*"))
		assert.are.equal(1, count("status >= 500"))
		assert.are.equal(2, count("not level: error"))
		assert.are.equal(2, count("level: (error or warn)"))
		assert.are.equal(1, count("service: checkout and level: error"))
		assert.are.equal(1, count("service:checkout level:error"))
		assert.are.equal(1, count("tags: slow"))
		assert.are.equal(1, count("tags: *"))
		assert.are.equal(0, count("tags: \\*"), "an escaped star is a plain star")
	end)

	it("matches whole words", function()
		local records = {
			rec(1, "watch mode on"),
			rec(2, "started watching files"),
			rec(3, "file-watch ready"),
			rec(4, "rewatched"),
		}
		local function found(q)
			return vim.tbl_map(function(r)
				return r.fields.message
			end, assert(search.filter(records, req({ query = q }))))
		end

		assert.are.same({ "watch mode on", "file-watch ready" }, found("watch"))
		assert.are.same({ "watch mode on", "file-watch ready" }, found("message: watch"))
		assert.are.same({ "watch mode on", "file-watch ready" }, found('message: "watch"'))
		assert.are.same({ "file-watch ready" }, found('"file watch"'))
		assert.are.same({ "watch mode on", "started watching files", "file-watch ready" }, found("message: watch*"))
		assert.are.same(
			{ "watch mode on", "started watching files", "file-watch ready", "rewatched" },
			found("message: *watch*")
		)
	end)

	it("applies filters", function()
		assert.are.equal(2, count("", { { field = "service", value = "checkout" } }))
		assert.are.equal(1, count("", { { field = "service", value = "checkout", negate = true } }))
		assert.are.equal(1, count("", { { field = "tags" } }))
	end)

	it("counts matching logs per step", function()
		local records = {
			rec(1000, "a", "error"),
			rec(1500, "b", "error"),
			rec(2500, "c", "error"),
			rec(2600, "d", "info"),
			{ fields = { level = "error", message = "no time" } },
		}
		assert.are.same(
			{ { time = 1000, count = 2 }, { time = 2000, count = 1 } },
			search.histogram(records, req({ query = "level: error" }), 1000)
		)
	end)
end)
