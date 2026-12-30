local history = require("lens.core.storage.history")

describe("history", function()
	local data_home = vim.env.XDG_DATA_HOME

	before_each(function()
		vim.env.XDG_DATA_HOME = vim.fn.tempname()
	end)

	after_each(function()
		vim.env.XDG_DATA_HOME = data_home
	end)

	it("keeps searches newest first, once per source", function()
		history.add({ query = "level: error", source = "vl", language = "logsql" })
		history.add({ query = "status: 500", source = "vl", language = "logsql" })
		history.add({ query = "level: error", source = "es", language = "kql" })
		history.add({ query = "level: error", source = "vl", language = "logsql" })
		history.add({ query = "  ", source = "vl", language = "logsql" })

		assert.are.same({
			{ query = "level: error", source = "vl", language = "logsql" },
			{ query = "level: error", source = "es", language = "kql" },
			{ query = "status: 500", source = "vl", language = "logsql" },
		}, history.list())
	end)
end)
