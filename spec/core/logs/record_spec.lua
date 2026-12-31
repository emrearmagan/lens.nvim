local record = require("lens.core.logs.record")

describe("record", function()
	it("flattens nested objects and keeps lists", function()
		local flat = record.flatten({ http = { request = { method = "GET" } }, tags = { "a", "b" } })
		assert.are.equal("GET", flat["http.request.method"])
		assert.are.same({ "a", "b" }, flat.tags)
	end)

	it("counts fields and their top values", function()
		local list = { { fields = { a = "x", b = 1 } }, { fields = { a = { "x", "x" } } }, { fields = { a = "y" } } }
		local fields = record.fields(list, { { name = "c", type = "keyword" } })
		assert.are.same({ "a", 3 }, { fields[1].name, fields[1].count })
		assert.are.same({ "c", 0, "keyword" }, { fields[3].name, fields[3].count, fields[3].type })
		local top = record.top(list, "a")
		assert.are.same({ "x", 2 }, { top[1].label, top[1].count })
	end)

	it("guesses columns from the fields", function()
		assert.are.same({ "time", "level", "msg" }, record.columns({ { fields = { level = "info", msg = "hi" } } }))
		assert.are.same({ "time", "document" }, record.columns({ { fields = { id = 1 } } }))
	end)

	it("reads a level or message column from the field the log has", function()
		local rec = { fields = { msg = "hi", lvl = "warn" } }
		assert.are.equal("hi", record.value(rec, "message"))
		assert.are.equal("warn", record.value(rec, "log.level"))
		assert.is_nil(record.value(rec, "host"))
	end)
end)
