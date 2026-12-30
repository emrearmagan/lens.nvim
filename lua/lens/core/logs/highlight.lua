-- Finds what to color in log text: levels, times, IPs, your rules and your search words.
--
-- Usage:
--   highlight.rules(query, language)   the built-in rules, then ui.highlights, then the words of a KQL search
--   highlight.spans(text, rules)       where the rules match, in rule order, so later ones win
--
-- Example:
--   local rules = highlight.rules("timeout", "kql")
--   highlight.spans("db timeout ERROR", rules)
--     { from = 11, to = 16, group = "LensLevelError" }   ERROR
--     { from = 3, to = 10, group = "LensMatch" }         timeout

local config = require("lens.config")
local kql = require("lens.core.languages.kql_parser")

local M = {}

---A Lua pattern, colored with a highlight group or a "#rrggbb" color.
---@alias LensHighlightRule { pattern: string, group?: string, color?: string }

---Turns text into a pattern that matches it in any case: "err" becomes "[Ee][Rr][Rr]".
---@param s string
---@return string
local function caseless(s)
	s = s:gsub("%W", "%%%0"):gsub("%a", function(c)
		return "[" .. c:upper() .. c:lower() .. "]"
	end)
	return s
end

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
	return { pattern = "%f[%a]" .. caseless(word) .. "%f[%A]", group = group }
end

---@type LensHighlightRule[]
local RULES = {
	-- 2026-04-06 and 17:23:46
	{ pattern = "%d%d%d%d%-%d%d%-%d%d", group = "LensTime" },
	{ pattern = "%d%d:%d%d:%d%d", group = "LensTime" },
	-- "GET /path HTTP/1.1"
	{ pattern = '"[^"]*"', group = "LensString" },
	-- 10.0.0.1
	{ pattern = "%f[%d]%d%d?%d?%.%d%d?%d?%.%d%d?%d?%.%d%d?%d?%f[%D]", group = "LensIp" },
	status("2", "LensHttp2xx"),
	status("3", "LensHttp3xx"),
	status("4", "LensHttp4xx"),
	status("5", "LensHttp5xx"),
	level("trace", "LensLevelTrace"),
	level("debug", "LensLevelDebug"),
	level("info", "LensLevelInfo"),
	level("warn", "LensLevelWarn"),
	level("warning", "LensLevelWarn"),
	level("error", "LensLevelError"),
	level("fatal", "LensLevelFatal"),
	level("critical", "LensLevelFatal"),
	level("panic", "LensLevelFatal"),
}

---Plain words from a KQL search, like "timeout" in "timeout and level: error".
---@param query string
---@return string[]
local function search_words(query)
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
		elseif n.kind == "match" and not n.field and not negated then
			local words = n.phrase and { n.value } or vim.split(n.value, "%s+", { trimempty = true })
			for _, word in ipairs(words) do
				word = word:gsub("%*", "")
				if #word >= 2 then
					out[#out + 1] = word
				end
			end
		end
	end
	walk(kql.parse(query), false)
	return out
end

---@param query? string
---@param language? string
---@return LensHighlightRule[]
function M.rules(query, language)
	local out = vim.list_extend({}, RULES)
	vim.list_extend(out, config.options.ui.highlights)
	if language == "kql" and query then
		for _, word in ipairs(search_words(query)) do
			out[#out + 1] = { pattern = caseless(word), group = "LensMatch" }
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
