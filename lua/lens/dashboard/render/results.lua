local config = require("lens.config")
local highlight = require("lens.core.logs.highlight")
local highlights = require("lens.ui.highlights")
local icons = require("lens.ui.icons")
local keymaps = require("lens.core.keymaps")
local record = require("lens.core.logs.record")
local tbl = require("lens.ui.table")
local time = require("lens.core.logs.time")
local util = require("lens.ui.util")

local M = {}

---@param query string
---@param language LensLanguage
---@param range string
---@param width integer
---@return string
---@return LensHighlight[]
local function query_line(query, language, range, width)
	local right = language.label .. "  " .. icons.clock .. " " .. range .. " "
	local prefix = " " .. icons.prompt .. " "
	local room = width - util.width(right)
	local empty = query == ""
	local body = util.truncate(
		empty and ("Search" .. keymaps.hint("ui.search")) or util.oneline(query),
		room - util.width(prefix) - 2
	)
	local line = util.pad(prefix .. body, room) .. right

	local clock = #line - #right + #language.label + 2
	local hls = {
		{ line = 1, col = 1, end_col = 1 + #icons.prompt, group = "LensMuted" },
		{ line = 1, col = clock, end_col = clock + #icons.clock, group = "LensMuted" },
	}
	if empty then
		hls[#hls + 1] = { line = 1, col = #prefix, end_col = #prefix + #body, group = "LensMuted" }
	end

	return line, hls
end

---@param value any
---@return string text
---@return boolean missing
local function display(value)
	if value == nil or value == vim.NIL then
		return "-", true
	end

	if type(value) == "table" and vim.islist(value) then
		local parts = {}
		for _, v in ipairs(value) do
			parts[#parts + 1] = record.tostring(v)
		end
		return util.oneline(table.concat(parts, ", ")), false
	end

	return util.oneline(record.tostring(value)), false
end

---@param rec LensRecord
---@return string
local function document(rec)
	local keys = vim.tbl_keys(rec.fields)
	table.sort(keys)

	local parts = {}
	for i, key in ipairs(keys) do
		parts[i] = key .. ": " .. display(rec.fields[key])
	end

	return table.concat(parts, "  ")
end

---@param rec LensRecord
---@param column string
---@param fmt string
---@return string text
---@return boolean missing
local function cell_text(rec, column, fmt)
	if column == "time" then
		if rec.time then
			return time.format(rec.time, fmt), false
		end
		return "-", true
	elseif column == "document" then
		return document(rec), false
	end

	return display(rec.fields[column])
end

---@param lines string[]
---@param hls LensHighlight[]
---@param result LensResult|string|nil
---@param width integer
local function status(lines, hls, result, width)
	local function add(text, group)
		lines[#lines + 1] = text
		if group then
			hls[#hls + 1] = { line = #lines - 1, col = 0, end_col = #text, group = group }
		end
	end

	if type(result) == "string" then
		add("  " .. icons.error .. " Search failed", "LensError")
		add("")
		for _, part in ipairs(vim.split(result, "\n")) do
			for _, chunk in ipairs(util.wrap(part, width - 4)) do
				add("    " .. chunk, "LensError")
			end
		end
		add("")
		add(
			"  Edit the query" .. keymaps.hint("ui.search") .. " or try again" .. keymaps.hint("ui.refresh_view"),
			"LensMuted"
		)
	elseif result then
		add("  No results", "LensMuted")
	else
		add("  Searching", "LensMuted")
	end
end

---@param opts { view: LensViewConfig, language: LensLanguage, range: string, result: LensResult|string|nil, width: integer }
---@return { lines: string[], hls: LensHighlight[], first: integer|nil }
function M.render(opts)
	local query, hls = query_line(opts.view.query or "", opts.language, opts.range, opts.width)
	local lines = { "", query, "" }
	local result = opts.result
	if type(result) ~= "table" or #result.records == 0 then
		status(lines, hls, result, opts.width)
		return { lines = lines, hls = hls }
	end

	local records = result.records
	local names = opts.view.columns or record.columns(records)
	local widths = opts.view.widths or {}
	local fmt = config.options.ui.time_format
	local columns = {}
	for i, name in ipairs(names) do
		local fixed = widths[name] or (name == "time" and util.width(time.format(time.now(), fmt)) or nil)
		columns[i] = { label = name, width = fixed }
	end

	local texts, missing = {}, {}
	for r, rec in ipairs(records) do
		texts[r], missing[r] = {}, {}
		for i, name in ipairs(names) do
			texts[r][i], missing[r][i] = cell_text(rec, name, fmt)
		end
	end

	local grid = tbl.render(columns, texts, opts.width)
	hls[#hls + 1] = { line = #lines, col = 0, end_col = #grid.header, group = "LensMuted" }
	lines[#lines + 1] = grid.header

	local first = #lines + 1
	local rules = highlight.rules(opts.view.query, opts.language.name)
	for r, line in ipairs(grid.lines) do
		local n = #lines
		for i, cell in ipairs(grid.cells[r]) do
			if missing[r][i] or names[i] == "time" then
				hls[#hls + 1] = { line = n, col = cell.from, end_col = cell.to, group = "LensMuted" }
			else
				for j, s in ipairs(highlight.spans(line:sub(cell.from + 1, cell.to), rules)) do
					-- Later spans win where they overlap.
					hls[#hls + 1] = {
						line = n,
						col = cell.from + s.from,
						end_col = cell.from + s.to,
						group = s.group or highlights.color(s.color),
						priority = 200 + j,
					}
				end
			end
		end
		lines[n + 1] = line
	end

	return { lines = lines, hls = hls, first = first }
end

return M
