-- Query languages: their name, label and keywords.
--
-- Usage:
--   languages = { languages.kql, languages.lucene }   a provider's languages, the first is the default

---@class LensLanguage
---@field name string Its id, like "logsql"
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

return M
