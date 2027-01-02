local config = require("lens.config")
local display = require("lens.ui.display")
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

---@param lines string[]
---@param hls LensHighlight[]
---@param view LensViewConfig
---@param source LensSource
---@param language LensLanguage
---@param range string
---@param width integer
local function search(lines, hls, view, source, language, range, width)
	local query = view.query or ""
	local place = source.name .. (view.target and (" " .. icons.prompt .. " " .. view.target) or "")
	local right = place .. "   " .. language.label .. "  " .. icons.clock .. " " .. range .. " "
	local prefix = " " .. icons.prompt .. " "
	local room = width - util.width(right)
	local empty = query == ""
	local body = util.truncate(
		empty and ("Search" .. keymaps.hint("ui.search")) or util.oneline(query),
		room - util.width(prefix) - 2
	)
	local line = util.pad(prefix .. body, room) .. right

	local n = #lines
	local start = #line - #right
	local clock = start + #place + 3 + #language.label + 2
	if view.target then
		local col = start + #source.name + 1
		hls[#hls + 1] = { line = n, col = col, end_col = col + #icons.prompt, group = "LensMuted" }
	end
	hls[#hls + 1] = { line = n, col = clock, end_col = clock + #icons.clock, group = "LensMuted" }
	if empty then
		hls[#hls + 1] = { line = n, col = 1, end_col = #prefix + #body, group = "LensMuted" }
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
	local content = display.new(records, {
		columns = view.columns,
		query = view.query,
		language = language,
		highlights = config.options.ui.highlights,
		time_format = config.options.ui.time_format,
	})
	local widths = view.widths or {}
	local fmt = config.options.ui.time_format
	local arrow = view.sort == "asc" and icons.ascending or icons.descending
	local columns = {}
	for i, name in ipairs(content.columns) do
		local max = widths[name] or (name == "time" and util.width(time.format(time.now(), fmt)) or nil)
		columns[i] = { label = name == "time" and (name .. " " .. arrow) or name, max = max }
	end

	local grid = tbl.render(columns, content.rows, width)
	lines[#lines + 1] = grid.header

	local first = #lines + 1
	for r, line in ipairs(grid.lines) do
		local n = #lines
		for i, c in ipairs(grid.cells[r]) do
			for j, s in ipairs(content.spans(i, line:sub(c.from + 1, c.to))) do
				-- Later spans win where they overlap.
				hls[#hls + 1] = {
					line = n,
					col = c.from + s.from,
					end_col = c.from + s.to,
					group = s.group,
					priority = 200 + j,
				}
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

---@param opts { view: LensViewConfig, source: LensSource, language: LensLanguage, range: string, result: LensResult|string|nil, histogram: LensHistogramBar[]|false|nil, width: integer, height: integer }
---@return { lines: string[], hls: LensHighlight[], first: integer|nil, histogram_line: integer|nil }
function M.render(opts)
	local lines, hls = { "" }, {}
	search(lines, hls, opts.view, opts.source, opts.language, opts.range, opts.width)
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
