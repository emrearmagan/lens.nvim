local query = require("lens.completion.query")
local languages = require("lens.core.languages")

local records = {
	{ fields = { level = "error", app = "api" } },
	{ fields = { level = "info", app = "web worker" } },
}

local function complete(language, arglead, before, fields)
	return query.candidates(
		{ language = language, records = records, known = fields or {} },
		arglead,
		before or arglead
	)
end

describe("query completion", function()
	it("offers fields, fields the provider knows and keywords", function()
		assert.are.same({ "level:" }, complete(languages.kql, "lev"))
		assert.are.same({ "trace.id:" }, complete(languages.kql, "tra", nil, { { name = "trace.id" } }))
		assert.are.same({ "and" }, complete(languages.kql, "an"))
	end)

	it("offers values after the separator", function()
		assert.are.same({ "level:error" }, complete(languages.kql, "level:e"))
		assert.are.same({ '"web worker"' }, complete(languages.kql, "w", "app: w"))
	end)

	it("quotes every value when the language needs it", function()
		assert.are.same({ 'app="api"' }, complete(languages.logql, "app=a"))
	end)

	it("keeps a brace or bracket in front of the word", function()
		assert.are.same({ '{app="api"' }, complete(languages.logql, "{app=a"))
		assert.are.same({ "(level:" }, complete(languages.kql, "(lev"))
	end)

	it("offers rare values too, not just the most common", function()
		local many = { { fields = { app = "zeta" } } }
		for i = 1, 25 do
			many[#many + 1] = { fields = { app = "a" .. i } }
			many[#many + 1] = { fields = { app = "a" .. i } }
		end
		local ctx = { language = languages.kql, records = many, known = {} }
		assert.are.same({ "app:zeta" }, query.candidates(ctx, "app:ze", "app:ze"))
	end)
end)
