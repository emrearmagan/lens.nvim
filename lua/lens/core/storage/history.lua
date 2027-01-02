local storage = require("lens.core.storage")
local time = require("lens.core.logs.time")

local M = {}

local FILE = "history.json"
local LIMIT = 100

---@class LensHistoryEntry
---@field query string
---@field source string
---@field language LensLanguageName
---@field filters? LensFilter[]
---@field total? integer
---@field time integer

---Newest first.
---@return LensHistoryEntry[]
function M.list()
	local list = storage.read(FILE)
	return type(list) == "table" and list or {}
end

---@param entry { query: string, source: string, language: LensLanguageName, filters?: LensFilter[], total?: integer }
function M.add(entry)
	local filters = entry.filters and #entry.filters > 0 and entry.filters or nil
	if vim.trim(entry.query) == "" and not filters then
		return
	end

	local list = vim.tbl_filter(function(e)
		return e.query ~= entry.query or e.source ~= entry.source or not vim.deep_equal(e.filters, filters)
	end, M.list())
	table.insert(list, 1, {
		query = entry.query,
		source = entry.source,
		language = entry.language,
		filters = filters,
		total = entry.total,
		time = time.now(),
	})

	storage.write(FILE, vim.list_slice(list, 1, LIMIT))
end

return M
