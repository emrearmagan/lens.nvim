local highlight = require("lens.core.logs.highlight")
local languages = require("lens.core.languages")

local function groups(text, query, language, field, custom)
	local out = {}
	for _, s in ipairs(highlight.spans(text, highlight.rules(query, language, field, custom))) do
		out[#out + 1] = text:sub(s.from + 1, s.to) .. "=" .. (s.group or s.color)
	end
	return out
end

describe("highlight", function()
	it("colors level words in any case, only whole words", function()
		assert.are.same({ "debug=LensMuted", "ERROR=LensError" }, groups("debug: ERROR in errors.go"))
		assert.are.same({ "INFO=LensInfo" }, groups("INFO informed"))
	end)

	it("colors search words as whole words, not other fields or negated ones", function()
		local query = "timeout and level: error and not retry"
		assert.are.same({ "Timeout=LensMatch" }, groups("Timeout, retry later", query, languages.kql))
		assert.are.same({ "watch=LensMatch" }, groups("watching the watch", "watch", languages.kql))
		assert.are.same(
			{ "watching=LensMatch", "watch=LensMatch" },
			groups("watching the watch", "watch*", languages.kql)
		)
		assert.are.same({ "succeeded=LensMatch" }, groups("succeeded", "message: succee*", languages.kql, "message"))
		assert.are.same({}, groups("succeeded", "message: succee*", languages.kql, "host"))
		assert.are.same({}, groups("timeout", "timeout", languages.lucene))
	end)

	it("adds your rules after the built-in ones and stops on empty matches", function()
		local custom = {
			{ pattern = "%d%d", group = "Status" },
			{ pattern = "user", color = "#50fa7b" },
			{ pattern = "x*", group = "Empty" },
		}
		assert.are.same({ "warn=LensWarn", "42=Status", "user=#50fa7b" }, groups("warn 42 user", nil, nil, nil, custom))
	end)

	it("colors times and HTTP errors", function()
		local text = '2026-04-06 17:23:46 10.0.200.1:443 "GET /200" status=503 took 503ms'
		assert.are.same({
			"2026-04-06=LensMuted",
			"17:23:46=LensMuted",
			"503=LensError",
		}, groups(text))
	end)

	it("mutes whole ISO times", function()
		for _, stamp in ipairs({ "2026-12-30T21:25:59.799812+01:00", "2026-12-30T21:25:59Z", "2026-12-30 21:26:04.457" }) do
			local text = stamp .. " sshd: closed"
			local muted = {}
			for _, s in ipairs(highlight.spans(text, highlight.rules())) do
				for i = s.from + 1, s.to do
					muted[i] = s.group
				end
			end

			for i = 1, #stamp do
				if stamp:sub(i, i) ~= " " then
					assert.are.equal("LensMuted", muted[i], stamp .. " at " .. i)
				end
			end
			assert.is_nil(muted[#stamp + 2])
		end
	end)
end)
