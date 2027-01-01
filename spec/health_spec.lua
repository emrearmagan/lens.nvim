---@diagnostic disable: duplicate-set-field
local config = require("lens.config")
local health = require("lens.health")

local LEVELS = { "start", "ok", "info", "warn", "error" }
local real = {}
local reports = {}

before_each(function()
	reports = {}
	for _, level in ipairs(LEVELS) do
		real[level] = vim.health[level]
		vim.health[level] = function(msg)
			reports[#reports + 1] = level .. ": " .. msg
		end
	end
end)

after_each(function()
	for _, level in ipairs(LEVELS) do
		vim.health[level] = real[level]
	end
end)

---@param opts LensConfig
---@param level string
---@return string[]
local function check(opts, level)
	config.setup(opts)
	health.check()
	return vim.tbl_filter(function(r)
		return vim.startswith(r, level .. ": ")
	end, reports)
end

describe("health", function()
	it("reports sources Lens can't use", function()
		local errors = check({
			sources = {
				victorialogs = { { url = "http://vl:9428" } },
				graylog = { prod = { url = "http://graylog" } },
				docker = {
					api = { container = "api", transform = { { "nope" } } },
					web = { container = "web", views = { { query = "no name" } } },
					shell = { container = "shell", transport = { type = "mcp" } },
				},
				loki = {
					web = { url = "http://loki:3100" },
				},
			},
		}, "error")
		assert.are.same({
			"error: docker.api: unknown transform nope",
			"error: docker.shell: docker can't use transport mcp",
			"error: docker.web: every view needs a name",
			"error: graylog.prod: unknown type graylog",
			"error: loki.web: the name is also used by docker.web",
			"error: sources.victorialogs: name each source, like victorialogs = { prod = { ... } }",
		}, errors)
	end)

	it("reports keys bound twice", function()
		local warnings = check({ keymaps = { logs = { sort = "F" } } }, "warn")
		assert.is_true(vim.tbl_contains(warnings, "warn: keymaps: F is bound to logs.follow and logs.sort"))
	end)

	it("reports panel widths that are not a share of the window", function()
		local errors = check({ ui = { fields = { width = 36 } } }, "error")
		assert.are.same({ "error: ui.fields.width is a share of the window, between 0 and 1" }, errors)
	end)

	it("passes a good config", function()
		local sources = {
			victorialogs = { home = { url = "http://vl:9428" } },
			elasticsearch = { logs = { url = "https://mcp.test/mcp", transport = { type = "mcp" } } },
		}
		assert.are.same({}, check({ sources = sources }, "error"))
		assert.is_true(vim.tbl_contains(reports, "ok: victorialogs.home"))
		assert.is_true(vim.tbl_contains(reports, "ok: No key is bound twice"))
	end)
end)
