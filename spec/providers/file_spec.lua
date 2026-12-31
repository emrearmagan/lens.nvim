---@diagnostic disable: need-check-nil
local providers = require("lens.providers")
local support = require("spec.support.providers")

local req, search = support.req, support.search

describe("file", function()
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p")
	local log = dir .. "/app.log"
	vim.fn.writefile({
		"2025-12-28T10:00:00Z INFO started",
		'{"time":"2025-12-28T10:00:01Z","level":"error","msg":"boom","user":"7"}',
		"level=warn msg=slow time=2025-12-28T10:00:02Z",
	}, log)

	it("reads files", function()
		local err, res = search("file", { name = "f", type = "file", path = log })
		assert.are.equal(nil, err)
		assert.are.equal(3, #res.records)
		assert.are.equal("slow", res.records[1].fields.msg)
		assert.are.equal(3, res.total)
		local _, errors = search("file", { name = "f2", type = "file", path = log }, { query = "level: error" })
		assert.are.equal(1, #errors.records)
		assert.are.equal("7", errors.records[1].fields.user)
	end)

	it("reads every file a glob matches", function()
		vim.fn.writefile({ "2025-12-28T10:00:03Z INFO other" }, dir .. "/other.log")
		local _, res = search("file", { name = "g", type = "file", path = dir .. "/*.log" })
		assert.are.equal(4, #res.records)
		assert.are.equal("other.log", res.records[1].fields.file)
	end)

	it("transforms records before searching them", function()
		local source = {
			name = "t",
			type = "file",
			path = log,
			transform = {
				function(rec)
					rec.fields.app = "shop"
					return rec.fields.level ~= "warn" and rec or nil
				end,
			},
		}
		local _, res = search("file", source, { query = "app: shop" })
		assert.are.equal(2, #res.records)
		assert.are.equal(2, res.total)
	end)

	it("follows a file and passes only logs that match", function()
		local path = dir .. "/live.log"
		vim.fn.writefile({}, path)
		local got = {}
		local stop = providers
			.get("file")
			.follow({ name = "live", type = "file", path = path }, req({ query = "level: error" }), function(records)
				for _, rec in ipairs(records) do
					got[#got + 1] = rec.fields.msg
				end
			end, function() end)
		vim.wait(200)
		vim.fn.writefile({ '{"level":"info","msg":"a"}', '{"level":"error","msg":"b"}' }, path, "a")
		vim.wait(3000, function()
			return #got > 0
		end)
		stop()
		assert.are.same({ "b" }, got)
	end)

	it("follows several files and keeps a stack trace in one record", function()
		local a, b = dir .. "/a.log", dir .. "/b.log"
		vim.fn.writefile({}, a)
		vim.fn.writefile({}, b)
		local got = {}
		local stop = providers
			.get("file")
			.follow({ name = "many", type = "file", path = { a, b } }, req(), function(records)
				for _, rec in ipairs(records) do
					got[#got + 1] = rec
				end
			end, function() end)
		vim.wait(200)
		vim.fn.writefile({ "2025-12-28T10:00:00Z ERROR boom", "    at main.go:12" }, b, "a")
		vim.wait(3000, function()
			return #got > 0
		end)
		vim.fn.writefile({ "2025-12-28T10:00:01Z INFO next" }, a, "a")
		vim.wait(3000, function()
			return #got > 1
		end)
		stop()
		assert.are.same({ "b.log", "a.log" }, { got[1].fields.file, got[2].fields.file })
		assert.matches("main.go:12", got[1].raw)
	end)

	it("reports missing files", function()
		local err = search("file", { name = "f3", type = "file", path = dir .. "/nope.log" })
		assert.matches("No readable file", err)
	end)

	it("pages through a file", function()
		local source = { name = "f4", type = "file", path = log }
		local _, first = search("file", source, { size = 2 })
		assert.are.equal(2, #first.records)
		local _, second = search("file", source, { size = 2, cursor = first.next })
		assert.are.equal(1, #second.records)
		assert.are.equal("2025-12-28T10:00:00Z INFO started", second.records[1].fields.message)
		assert.are.equal(nil, second.next)
	end)
end)
