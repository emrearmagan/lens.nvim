-- Finds what to color in log text: levels, times, empty values, HTTP errors, your rules and your search words.
--
-- Usage:
--   highlight.rules(query, language, field, custom)   the built-in rules, then your custom ones, then the search words for that field
--   highlight.spans(text, rules)       where the rules match, in rule order, so later ones win
--
-- Example:
--   local rules = highlight.rules("timeout", languages.kql)
--   highlight.spans("db timeout ERROR", rules)
--     { from = 11, to = 16, group = "LensError" }   ERROR
--     { from = 3, to = 10, group = "LensMatch" }         timeout

local languages = require("lens.core.languages")
local search = require("lens.core.logs.search")
local util = require("lens.core.util")

local M = {}

---A Lua pattern, colored with a highlight group or a "#rrggbb" color.
---@alias LensHighlightRule { pattern: string, group?: string, color?: string }

---An HTTP status code standing on its own, like 503 in "status=503".
---@param first string first digit, like "5"
---@param group string
---@return LensHighlightRule
local function status(first, group)
	return { pattern = "%f[%w%.:/%-]" .. first .. "%d%d%f[^%w%.:/%-]", group = group }
end

---A level word in any case, like "error", "Error" or "ERROR".
---@param word string
---@param group string
---@return LensHighlightRule
local function level(word, group)
	return { pattern = "%f[%a]" .. util.caseless(word) .. "%f[%A]", group = group }
end

---@type LensHighlightRule[]
local RULES = {
	{ pattern = "%d%d%d%d%-%d%d%-%d%dT?", group = "LensMuted" },
	{ pattern = "%d%d:%d%d:%d%d[%.,]?%d*Z?", group = "LensMuted" },
	{ pattern = "%d%d:%d%d:%d%d[%.,]?%d*[%+%-]%d%d:?%d%d", group = "LensMuted" },
	{ pattern = "^%-%s*$", group = "LensMuted" },
	status("4", "LensWarn"),
	status("5", "LensError"),
	level("trace", "LensMuted"),
	level("debug", "LensMuted"),
	level("info", "LensInfo"),
	level("warn", "LensWarn"),
	level("warning", "LensWarn"),
	level("error", "LensError"),
	level("fatal", "LensError"),
	level("critical", "LensError"),
	level("panic", "LensError"),
}

---@param query? string
---@param language? LensLanguage
---@param field? string
---@param custom? LensHighlightRule[]
---@return LensHighlightRule[]
function M.rules(query, language, field, custom)
	local out = vim.list_extend({}, RULES)
	vim.list_extend(out, custom or {})

	if language and query then
		for _, term in ipairs(languages.terms(language, query)) do
			if not term.field or term.field == field then
				for _, pattern in ipairs(search.patterns(term)) do
					out[#out + 1] = { pattern = pattern, group = "LensMatch" }
				end
			end
		end
	end

	return out
end

---@param text string
---@param rules LensHighlightRule[]
---@return { from: integer, to: integer, group?: string, color?: string }[] spans 0-based byte columns, to is exclusive
function M.spans(text, rules)
	local out = {}
	for _, rule in ipairs(rules) do
		local init = 1
		while true do
			local a, b = text:find(rule.pattern, init)
			-- Stop on an empty match too, or we'd loop forever.
			if not a or b < a then
				break
			end
			out[#out + 1] = { from = a - 1, to = b, group = rule.group, color = rule.color }
			init = b + 1
		end
	end
	return out
end

return M
