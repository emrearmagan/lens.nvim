-- Columns are field names, plus two that aren't fields:
--   time       the log's time
--   document   all its fields in one cell

local highlight = require("lens.core.logs.highlight")
local highlights = require("lens.ui.highlights")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local util = require("lens.ui.util")

local M = {}

---@alias LensDisplayOpts { columns?: string[], query?: string, language?: LensLanguage, highlights?: LensHighlightRule[], time_format?: string }
---@alias LensSpan { from: integer, to: integer, group: string }

---@class LensDisplay
---@field columns string[]
---@field rows string[][]
---@field spans fun(i: integer, text: string): LensSpan[]

---@param value any
---@return string|nil
local function value_text(value)
	if value == nil or value == vim.NIL then
		return nil
	end
	if type(value) == "table" and vim.islist(value) then
		value = table.concat(vim.tbl_map(record.tostring, value), ", ")
	end
	return util.oneline(record.tostring(value))
end

---@type table<string, fun(rec: LensRecord, opts: LensDisplayOpts): string|nil>
local SPECIAL = {
	time = function(rec, opts)
		return rec.time and time.format(rec.time, opts.time_format)
	end,
	document = function(rec)
		local keys = vim.tbl_keys(rec.fields)
		table.sort(keys)
		local parts = {}
		for i, key in ipairs(keys) do
			parts[i] = key .. ": " .. (value_text(rec.fields[key]) or "-")
		end
		return table.concat(parts, "  ")
	end,
}

---@param rec LensRecord
---@param name string
---@param opts LensDisplayOpts
---@return string|nil
local function cell(rec, name, opts)
	local special = SPECIAL[name]
	if special then
		return special(rec, opts)
	end
	return value_text(rec.fields[name])
end

---@param records LensRecord[]
---@param opts? LensDisplayOpts
---@return LensDisplay
function M.new(records, opts)
	opts = opts or {}
	local columns = opts.columns or record.columns(records)
	local rows = {}
	for r, rec in ipairs(records) do
		rows[r] = {}
		for i, name in ipairs(columns) do
			rows[r][i] = cell(rec, name, opts) or "-"
		end
	end

	local rules = {}
	local function spans(i, text)
		rules[i] = rules[i] or highlight.rules(opts.query, opts.language, columns[i], opts.highlights)
		local out = {}
		for j, s in ipairs(highlight.spans(text, rules[i])) do
			out[j] = { from = s.from, to = s.to, group = s.group or highlights.color(s.color) }
		end
		return out
	end

	return { columns = columns, rows = rows, spans = spans }
end

return M
