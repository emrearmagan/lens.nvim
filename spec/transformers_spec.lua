--# selene: allow(mixed_table)
local parse = require("lens.core.logs.parse")
local transformers = require("lens.transformers")

describe("transformers", function()
	it("changes fields and drops records with a function", function()
		local list = { { fields = { level = "info" } }, { fields = { level = "debug" } } }
		local out = transformers.run(list, {
			function(rec)
				rec.fields.host = "web1"
				return rec.fields.level ~= "debug" and rec or nil
			end,
		})
		assert.are.equal(1, #out)
		assert.are.equal("web1", out[1].fields.host)
	end)

	it("runs registered steps in order", function()
		transformers.register("scale", function(rec, opts)
			rec.fields.n = rec.fields.n * opts.by
			return rec
		end)
		local out = transformers.run({ { fields = { n = 1 } }, { fields = { n = 2 } } }, {
			{ "scale", by = 10 },
			function(rec)
				rec.fields.n = rec.fields.n + 1
				return rec
			end,
		})
		assert.are.same({ { fields = { n = 11 } }, { fields = { n = 21 } } }, out)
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
		transformers.register("seen", function(rec, _, source)
			seen[#seen + 1] = source.name
			return rec
		end)
		transformers.run({ { fields = {} } }, {
			{ "seen" },
			function(rec, source)
				seen[#seen + 1] = source.name
				return rec
			end,
		}, { name = "api", type = "docker" })
		assert.are.same({ "api", "api" }, seen)
	end)
end)
