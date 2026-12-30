local config = require("lens.config")
local highlight = require("lens.core.logs.highlight")

local function groups(text, query, language)
	local out = {}
	for _, s in ipairs(highlight.spans(text, highlight.rules(query, language))) do
		out[#out + 1] = text:sub(s.from + 1, s.to) .. "=" .. (s.group or s.color)
	end
	return out
end

describe("highlight", function()
	it("colors level words in any case, only whole words", function()
		assert.are.same({ "info=LensLevelInfo", "ERROR=LensLevelError" }, groups("info: ERROR in errors.go"))
	end)

	it("colors plain search words, not fields or negated ones", function()
		local query = "timeout and level: error and not retry"
		assert.are.same({ "Timeout=LensMatch" }, groups("Timeout, retry later", query, "kql"))
		assert.are.same({}, groups("timeout", "timeout", "lucene"))
	end)

	it("adds your rules after the built-in ones and stops on empty matches", function()
		config.options.ui.highlights = {
			{ pattern = "%d%d", group = "Status" },
			{ pattern = "user", color = "#50fa7b" },
			{ pattern = "x*", group = "Empty" },
		}
		local out = groups("warn 42 user")
		config.options.ui.highlights = {}
		assert.are.same({ "warn=LensLevelWarn", "42=Status", "user=#50fa7b" }, out)
	end)

	it("colors times, quoted text, IPs and HTTP status codes", function()
		local text = '2026-04-06 17:23:46 10.0.200.1:443 "GET /200" status=503 took 503ms'
		assert.are.same({
			"2026-04-06=LensTime",
			"17:23:46=LensTime",
			'"GET /200"=LensString',
			"10.0.200.1=LensIp",
			"503=LensHttp5xx",
		}, groups(text))
	end)
end)
