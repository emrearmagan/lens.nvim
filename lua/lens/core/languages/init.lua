-- Query languages: their name, label, keywords and search words.
--
-- Usage:
--   languages = { languages.kql, languages.lucene }   a provider's languages, the first is the default

local kql = require("lens.core.languages.kql_parser")

---@param query string
---@return LensQueryNode[]
local function kql_terms(query)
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
		elseif n.kind == "match" and not negated then
			-- A lone * matches every log, not a word.
			if n.value ~= "*" then
				out[#out + 1] = n
			end
		end
	end

	walk(kql.parse(query), false)
	return out
end

---@param query string
---@return LensQueryNode[]
local function logsql_terms(query)
	local filters = " " .. query:match("^[^|]*")

	filters = filters:gsub("[%w_.]*:?%b{}", " ")
	filters = filters:gsub("%f[%w_]i(%b())", "%1")
	filters = filters:gsub("[%w_.]*:?[%w_]+%b()", " ")
	filters = filters:gsub("[%w_.]+:[<>]=?[^%s)]*", " ")
	filters = filters:gsub("([%s(])[-!]", "%1not ")

	-- field:value takes one word, KQL would take the words after it too.
	filters = filters:gsub('([%w_.]+:[^%s"()]+)', "(%1)")
	filters = filters:gsub('([%w_.]+:"[^"]*")', "(%1)")

	return kql_terms(filters)
end

---@param query string
---@return LensQueryNode[]
local function logql_terms(query)
	local out = {}

	for op, _, text in query:gmatch('|([=~])%s*(["`])(.-)%2') do
		if op == "~" then
			text = text:gsub("^%(%?i%)", "")
		end

		local regex = op == "~" and text:find("[%^%$%.%*%+%?%(%)%[%]{}|\\]")
		if text ~= "" and not regex then
			out[#out + 1] = { kind = "match", value = text, phrase = text:find("%s") ~= nil }
		end
	end

	return out
end

---@alias LensLanguageName "kql"|"lucene"|"logsql"|"logql"

---@class LensLanguage
---@field name LensLanguageName
---@field label string Its display name, like "LogsQL"
---@field keywords string[] Words like "and" or "|"
---@field separator string Between a field and its value, like ":"
---@field quote? boolean Values always get quotes, like {app="api"}

local M = {}

---@type LensLanguage
M.kql = {
	name = "kql",
	label = "KQL",
	separator = ":",
	keywords = { "and", "or", "not" },
}

---@type LensLanguage
M.lucene = {
	name = "lucene",
	label = "Lucene",
	separator = ":",
	keywords = { "AND", "OR", "NOT", "TO" },
}

---@type LensLanguage
M.logsql = {
	name = "logsql",
	label = "LogsQL",
	separator = ":",
	keywords = {
		"AND",
		"OR",
		"NOT",
		"_time:",
		"_stream:",
		"|",
		"sort",
		"by",
		"stats",
		"count()",
		"fields",
		"limit",
		"desc",
	},
}

-- Label values always need quotes: {app="api"}.
---@type LensLanguage
M.logql = {
	name = "logql",
	label = "LogQL",
	separator = "=",
	quote = true,
	keywords = { "|=", "!=", "|~", "!~", "|", "json", "logfmt", "line_format", "label_format" },
}

---The words the query searches for, each with its field if it has one.
---@param language LensLanguage
---@param query string
---@return LensQueryNode[]
function M.terms(language, query)
	if language.name == "kql" then
		return kql_terms(query)
	elseif language.name == "logsql" then
		return logsql_terms(query)
	elseif language.name == "logql" then
		return logql_terms(query)
	end
	return {}
end

return M
