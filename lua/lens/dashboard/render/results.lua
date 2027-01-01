local config = require("lens.config")
local highlight = require("lens.core.logs.highlight")
local highlights = require("lens.ui.highlights")
local histogram = require("lens.ui.histogram")
local icons = require("lens.ui.icons")
local keymaps = require("lens.core.keymaps")
local loading = require("lens.ui.loading")
local record = require("lens.core.logs.record")
local tbl = require("lens.ui.table")
local time = require("lens.core.logs.time")
local util = require("lens.ui.util")

local M = {}

local FILTER_VALUE = 15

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

---@param lines string[]
---@param hls LensHighlight[]
---@param query string
---@param language LensLanguage
---@param range string
---@param width integer
local function search(lines, hls, query, language, range, width)
	local right = language.label .. "  " .. icons.clock .. " " .. range .. " "
	local prefix = " " .. icons.prompt .. " "
	local room = width - util.width(right)
	local empty = query == ""
	local body = util.truncate(
		empty and ("Search" .. keymaps.hint("ui.search")) or util.oneline(query),
		room - util.width(prefix) - 2
	)
	local line = util.pad(prefix .. body, room) .. right

	local n = #lines
	local clock = #line - #right + #language.label + 2
	hls[#hls + 1] = { line = n, col = 1, end_col = 1 + #icons.prompt, group = "LensMuted" }
	hls[#hls + 1] = { line = n, col = clock, end_col = clock + #icons.clock, group = "LensMuted" }
	if empty then
		hls[#hls + 1] = { line = n, col = #prefix, end_col = #prefix + #body, group = "LensMuted" }
	end
	lines[n + 1] = line
end

---@param lines string[]
---@param hls LensHighlight[]
---@param list LensFilter[]
---@param width integer
local function filters(lines, hls, list, width)
	if #list == 0 then
		return
	end

	local n = #lines
	local line = ""
	for i, f in ipairs(list) do
		local chip = M.filter_label(f, FILTER_VALUE)
		local left = #list - i
		local more = left > 0 and ("   " .. left .. " more") or ""
		if util.width(line) + 3 + util.width(chip) + util.width(more) > width then
			local rest = "   " .. (left + 1) .. " more"
			hls[#hls + 1] = { line = n, col = #line + 3, end_col = #line + #rest, group = "LensMuted" }
			line = line .. rest
			break
		end

		local value = #line + 3 + #f.field + 2
		hls[#hls + 1] = { line = n, col = value, end_col = #line + 3 + #chip, group = highlights.filter(f) }
		line = line .. "   " .. chip
	end
	lines[n + 1] = line
end

---@param lines string[]
---@param hls LensHighlight[]
---@param result LensResult|string|nil
---@param width integer
---@param height integer
local function status(lines, hls, result, width, height)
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
		local text = loading.bounce(5) .. " Searching..."
		for _ = #lines + 2, math.floor(height / 2) do
			add("")
		end
		add(string.rep(" ", math.floor((width - util.width(text)) / 2)) .. text)
	end
end

---@param lines string[]
---@param hls LensHighlight[]
---@param records LensRecord[]
---@param view LensViewConfig
---@param language LensLanguage
---@param width integer
---@return integer first
local function logs(lines, hls, records, view, language, width)
	local names = view.columns or record.columns(records)
	local widths = view.widths or {}
	local fmt = config.options.ui.time_format
	local arrow = view.sort == "asc" and icons.ascending or icons.descending
	local columns = {}
	for i, name in ipairs(names) do
		local max = widths[name] or (name == "time" and util.width(time.format(time.now(), fmt)) or nil)
		columns[i] = { label = name == "time" and (name .. " " .. arrow) or name, max = max }
	end

	local texts, missing = {}, {}
	for r, rec in ipairs(records) do
		texts[r], missing[r] = {}, {}
		for i, name in ipairs(names) do
			if name == "time" then
				texts[r][i] = rec.time and time.format(rec.time, fmt) or "-"
			elseif name == "document" then
				local keys = vim.tbl_keys(rec.fields)
				table.sort(keys)
				local parts = {}
				for j, key in ipairs(keys) do
					parts[j] = key .. ": " .. display(rec.fields[key])
				end
				texts[r][i] = table.concat(parts, "  ")
			else
				texts[r][i], missing[r][i] = display(record.value(rec, name))
			end
		end
	end

	local grid = tbl.render(columns, texts, width)
	lines[#lines + 1] = grid.header

	local first = #lines + 1
	local rules = {}
	for i, name in ipairs(names) do
		rules[i] = highlight.rules(view.query, language.name, name, config.options.ui.highlights)
	end
	for r, line in ipairs(grid.lines) do
		local n = #lines
		for i, cell in ipairs(grid.cells[r]) do
			if missing[r][i] or names[i] == "time" then
				hls[#hls + 1] = { line = n, col = cell.from, end_col = cell.to, group = "LensMuted" }
			else
				for j, s in ipairs(highlight.spans(line:sub(cell.from + 1, cell.to), rules[i])) do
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

	return first
end

---@param filter LensFilter
---@param max? integer
---@return string
function M.filter_label(filter, max)
	local value = filter.value == nil and "*" or util.oneline(record.tostring(filter.value))
	if max then
		value = util.truncate(value, max)
	end
	return filter.field .. ": " .. value
end

---@param opts { view: LensViewConfig, language: LensLanguage, range: string, result: LensResult|string|nil, histogram: LensHistogramBar[]|false|nil, width: integer, height: integer }
---@return { lines: string[], hls: LensHighlight[], first: integer|nil, histogram_line: integer|nil }
function M.render(opts)
	local lines, hls = { "" }, {}
	search(lines, hls, opts.view.query or "", opts.language, opts.range, opts.width)
	filters(lines, hls, opts.view.filters or {}, opts.width)

	local result = opts.result
	local records = type(result) == "table" and result.records or {}
	local bars = opts.histogram
	local histogram_line
	if bars ~= false and type(result) ~= "string" then
		local line = " " .. (bars and histogram.render(bars, opts.width - 2) or loading.scan(opts.width - 2))
		hls[#hls + 1] = { line = #lines, col = 0, end_col = #line, group = bars and "LensAccent" or "LensMuted" }
		lines[#lines + 1] = line
		histogram_line = #lines
	end
	lines[#lines + 1] = ""

	if #records == 0 then
		status(lines, hls, result, opts.width, opts.height)
		return { lines = lines, hls = hls, histogram_line = histogram_line }
	end

	local first = logs(lines, hls, records, opts.view, opts.language, opts.width)
	return { lines = lines, hls = hls, first = first, histogram_line = histogram_line }
end

return M
