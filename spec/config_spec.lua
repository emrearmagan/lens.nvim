local config = require("lens.config")

describe("sources", function()
	it("reads sources grouped by type and named by key", function()
		config.setup({
			sources = {
				victorialogs = { home = { url = "http://vl:9428" } },
				docker = { api = { container = "api" } },
			},
		})
		local home = config.source("home") --[[@as LensHttpSource]]
		assert.are.equal("victorialogs", home.type)
		assert.are.equal("http://vl:9428", home.url)
		assert.are.equal("docker", config.source("api").type)
		assert.are.equal("api", config.sources[1].name)
		assert.are.equal(2, #config.sources, "no demo next to your sources")
	end)

	it("keeps views on their source", function()
		config.setup({
			sources = {
				victorialogs = {
					home = { url = "http://vl:9428", views = { { name = "Errors", query = "level: error" } } },
					plain = { url = "http://vl:9428" },
				},
			},
		})
		assert.are.equal("level: error", config.source("home").views[1].query)
		assert.are.same({}, config.source("plain").views)
	end)

	it("opens a demo file without sources", function()
		config.setup({})
		local demo = config.sources[1] --[[@as LensFileSource]]
		assert.are.equal(1, #config.sources)
		assert.are.equal("file", demo.type)
		assert.are.equal(1, vim.fn.filereadable(demo.path --[[@as string]]))
		assert.are.equal("demo", demo.name)
	end)

	it("leaves out unnamed sources and types without a provider", function()
		config.setup({
			sources = {
				victorialogs = { { url = "http://vl:9428" } },
				graylog = { prod = { url = "http://graylog" } },
				docker = { api = { container = "api" } },
			},
		})
		assert.are.same(
			{ "api" },
			vim.tbl_map(function(s)
				return s.name
			end, config.sources)
		)
	end)
end)
