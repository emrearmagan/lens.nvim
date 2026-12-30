local util = require("lens.core.util")

describe("util", function()
	it("quotes values", function()
		assert.are.equal('"a \\"b\\""', util.quote('a "b"'))
	end)

	it("cycles through a list and wraps around", function()
		local list = { "a", "b", "c" }
		assert.are.equal("a", util.cycle(list, "c", 1))
		assert.are.equal("c", util.cycle(list, "a", -1))
		assert.are.equal("a", util.cycle(list, "x", 1))
		assert.are.equal("c", util.cycle(list, "x", -1))
	end)

	it("keeps the last lines of output", function()
		assert.are.same({ "b", "c" }, util.lines("a\nb\nc\n", 2))
	end)
end)
