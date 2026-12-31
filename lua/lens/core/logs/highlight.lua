-- Finds what to color in log text: levels, times, HTTP errors, your rules and your search words.
--
-- Usage:
--   highlight.rules(query, language, field, custom)   the built-in rules, then your custom ones, then the KQL search words for that field
--   highlight.spans(text, rules)       where the rules match, in rule order, so later ones win
--
-- Example:
--   local rules = highlight.rules("timeout", "kql")
--   highlight.spans("db timeout ERROR", rules)
--     { from = 11, to = 16, group = "LensError" }   ERROR
--     { from = 3, to = 10, group = "LensMatch" }         timeout

local kql = require("lens.core.languages.kql_parser")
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

---Patterns for the search words that match a field: plain words, like "timeout" in
---"timeout and level: error", and the words given for that field.
---@param query string
---@param field? string
---@return string[]
local function search_patterns(query, field)
	local out = {}
	local function walk(n, negated)
		if not n then
			return
		end
		if n.kind == "and" or n.kind == "or" then
			for _, item in ipairs(n.items) do
				walk(item, negated)
			end
		elseif n.kind == "not" then
			walk(n.item, not negated)
		elseif n.kind == "match" and (not n.field or n.field == field) and not negated then
			vim.list_extend(out, search.patterns(n))
		end
	end
	walk(kql.parse(query), false)
	return out
end

---@param query? string
---@param language? string
---@param field? string
---@param custom? LensHighlightRule[]
---@return LensHighlightRule[]
function M.rules(query, language, field, custom)
	local out = vim.list_extend({}, RULES)
	vim.list_extend(out, custom or {})
	if language == "kql" and query then
		for _, pattern in ipairs(search_patterns(query, field)) do
			out[#out + 1] = { pattern = pattern, group = "LensMatch" }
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
