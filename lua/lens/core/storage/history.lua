local storage = require("lens.core.storage")
local time = require("lens.core.logs.time")

local M = {}

local FILE = "history.json"
local LIMIT = 100

---@class LensHistoryEntry
---@field query string
---@field source string
---@field language string
---@field total? integer
---@field time integer

---Newest first.
---@return LensHistoryEntry[]
function M.list()
	local list = storage.read(FILE)
	return type(list) == "table" and list or {}
end

---@param entry { query: string, source: string, language: string, total?: integer }
function M.add(entry)
	if vim.trim(entry.query) == "" then
		return
	end

	local list = vim.tbl_filter(function(e)
		return e.query ~= entry.query or e.source ~= entry.source
	end, M.list())
	table.insert(list, 1, {
		query = entry.query,
		source = entry.source,
		language = entry.language,
		total = entry.total,
		time = time.now(),
	})

	storage.write(FILE, vim.list_slice(list, 1, LIMIT))
end

return M
