---@diagnostic disable: need-check-nil
local support = require("spec.support.providers")

local search = support.search

describe("command", function()
	it("runs commands", function()
		local cmd = { "printf", "a=1 b=2\\nERROR oops\\n" }
		local err, res = search("command", { name = "c", type = "command", cmd = cmd })
		assert.are.equal(nil, err)
		assert.are.equal(2, #res.records)
		local err2 = search("command", { name = "c2", type = "command", cmd = { "lens-not-a-command" } })
		assert.is_truthy(err2)
	end)
end)
