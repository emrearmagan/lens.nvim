--# selene: allow(mixed_table)
local parse = require("lens.core.logs.parse")
local transformers = require("lens.transformers")

describe("transformers", function()
	it("changes fields and drops records with a function", function()
		local list = { { fields = { level = "info" } }, { fields = { level = "debug" } } }
		local out = transformers.run(list, {
			function(fields)
				fields.host = "web1"
				return fields.level ~= "debug" and fields or nil
			end,
		})
		assert.are.equal(1, #out)
		assert.are.equal("web1", out[1].fields.host)
	end)

	it("runs registered steps in order", function()
		transformers.register("first", function(records, opts)
			return vim.list_slice(records, 1, opts.n)
		end)
		local out = transformers.run({ { fields = { n = 1 } }, { fields = { n = 2 } } }, {
			{ "first", n = 1 },
			function(fields)
				fields.n = fields.n * 10
				return fields
			end,
		})
		assert.are.same({ { fields = { n = 10 } } }, out)
	end)

	it("sets the time from a field, or from a common one when missing", function()
		local out = transformers.run({
			{ fields = { ts = 1766937104 } },
			{ fields = { time = "2020-01-01T00:00:00Z", created = "2025-12-28T15:51:44Z" } },
			{ time = 5, fields = { time = "2020-01-01T00:00:00Z" } },
		}, { { "time", field = "created" } })
		assert.are.same({ 1766937104000, 1766937104000, 5 }, {
			out[1].time,
			out[2].time,
			out[3].time,
		})
	end)

	it("extracts fields from the message field", function()
		local out = transformers.run({
			{ fields = { message = '{"level":"error","http":{"status":503}}' } },
			{ fields = { _msg = 'level=warn msg="disk full"' } },
			{ fields = { log = "2025-12-28T15:51:44Z WARN slow user=42" } },
		}, { { "extract" } })
		assert.are.equal("error", out[1].fields.level)
		assert.are.equal(503, out[1].fields["http.status"])
		assert.are.equal("disk full", out[2].fields.msg)
		assert.are.same({ "WARN", "42", nil }, { out[3].fields.level, out[3].fields.user, out[3].fields.message })
		assert.are.equal(1766937104000, out[3].time)
	end)

	it("extracts only the field it's given", function()
		local out = transformers.run({
			{ fields = { message = "level=info msg=outer", data = "level=error code=7" } },
		}, { { "extract", field = "data" } })
		assert.are.same({ "error", "7" }, { out[1].fields.level, out[1].fields.code })
		assert.is_nil(out[1].fields.msg)
	end)

	it("reads the line inside docker's log files", function()
		local rec = parse.line('{"log":"level=info msg=started\\n","stream":"stdout","time":"2025-12-28T15:51:44Z"}')
		local out = transformers.run({ rec }, { { "extract" } })
		assert.are.same(
			{ "info", "started", "stdout", 1766937104000 },
			{ out[1].fields.level, out[1].fields.msg, out[1].fields.stream, out[1].time }
		)
	end)

	it("passes the source to every step", function()
		local seen = {}
		transformers.register("seen", function(records, _, source)
			seen[#seen + 1] = source.name
			return records
		end)
		transformers.run({ { fields = {} } }, {
			{ "seen" },
			function(fields, source)
				seen[#seen + 1] = source.name
				return fields
			end,
		}, { name = "api", type = "docker" })
		assert.are.same({ "api", "api" }, seen)
	end)
end)
