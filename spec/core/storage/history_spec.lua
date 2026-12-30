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
		history.add({ query = "level: error", source = "vl", language = "logsql", total = 3 })
		history.add({ query = "status: 500", source = "vl", language = "logsql" })
		history.add({ query = "level: error", source = "es", language = "kql", total = 10 })
		history.add({ query = "level: error", source = "vl", language = "logsql", total = 5 })
		history.add({ query = "  ", source = "vl", language = "logsql" })

		local list = history.list()
		for _, entry in ipairs(list) do
			assert.is_number(entry.time)
			entry.time = nil
		end
		assert.are.same({
			{ query = "level: error", source = "vl", language = "logsql", total = 5 },
			{ query = "level: error", source = "es", language = "kql", total = 10 },
			{ query = "status: 500", source = "vl", language = "logsql" },
		}, list)
	end)

	it("keeps the same query with other filters apart", function()
		local api = { { field = "service", value = "api" } }
		history.add({ query = "level: error", source = "es", language = "kql" })
		history.add({ query = "level: error", source = "es", language = "kql", filters = api })
		history.add({ query = "", source = "es", language = "kql", filters = api })
		history.add({ query = "level: error", source = "es", language = "kql", filters = {} })

		local list = history.list()
		for _, entry in ipairs(list) do
			entry.time = nil
		end
		assert.are.same({
			{ query = "level: error", source = "es", language = "kql" },
			{ query = "", source = "es", language = "kql", filters = api },
			{ query = "level: error", source = "es", language = "kql", filters = api },
		}, list)
	end)
end)
