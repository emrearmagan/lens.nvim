local config = require("lens.config")
local keymaps = require("lens.core.keymaps")

describe("keymaps", function()
	after_each(function()
		config.options = vim.deepcopy(config.defaults)
	end)

	it("resolves keys, lists and disabled actions", function()
		config.options.keymaps.logs.follow = { "F", "<C-f>" }
		config.options.keymaps.logs.sort = false
		assert.are.same({ "F", "<C-f>" }, keymaps.resolve("logs.follow"))
		assert.are.same({ "q" }, keymaps.resolve("ui.close"))
		assert.is_nil(keymaps.resolve("logs.sort"))
		assert.are.equal(" (F)", keymaps.hint("logs.follow"))
		assert.are.equal("", keymaps.hint("logs.sort"))
	end)

	it("reports keys bound to two actions, also across groups", function()
		assert.are.same({}, keymaps.validate())
		config.options.keymaps.logs.sort = "F"
		config.options.keymaps.logs.history = "y"
		assert.are.same({
			"keymaps: F is bound to logs.follow and logs.sort",
			"keymaps: y is bound to logs.history and ui.copy",
		}, keymaps.validate())
	end)
end)
