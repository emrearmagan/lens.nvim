local util = require("lens.ui.util")

local M = {}

local MAX_WIDTH = 40
local MIN_WIDTH = 6

---@class LensTable
---@field header string
---@field lines string[]
---@field cells { from: integer, to: integer }[][] Byte ranges

---@param label string
---@param width integer
---@return string
local function fit(label, width)
	local from = 1
	while util.width(label) > width do
		local first, last = label:find("[^./][^./]+[./]", from)
		if not first then
			break
		end
		label = label:sub(1, first) .. label:sub(last)
		from = first + 2
	end
	return label
end

---@param columns { label: string, max?: integer }[]
---@param rows string[][]
---@param width integer
---@return LensTable
function M.render(columns, rows, width)
	local n = #columns
	local labels, widths, mins = {}, {}, {}
	-- One space of margin, two between columns.
	local used = 1 + 2 * (n - 1)
	for i, col in ipairs(columns) do
		local content = 0
		for _, row in ipairs(rows) do
			content = math.max(content, util.width(row[i]))
		end
		labels[i] = fit(col.label, math.min(content, col.max or content))
		local w = math.max(util.width(labels[i]), content)
		widths[i] = math.min(w, col.max or (i < n and MAX_WIDTH or w))
		mins[i] = col.max and widths[i] or math.min(MIN_WIDTH, widths[i])
		used = used + widths[i]
	end

	while used > width do
		local widest
		for i = 1, n do
			if widths[i] > mins[i] and (not widest or widths[i] > widths[widest]) then
				widest = i
			end
		end
		if not widest then
			break
		end

		widths[widest] = widths[widest] - 1
		used = used - 1
	end

	local function line(texts)
		local out, cells = " ", {}
		for i = 1, n do
			local text = i == n and util.truncate(texts[i], widths[i]) or util.pad(texts[i], widths[i])
			cells[i] = { from = #out, to = #out + #text }
			out = out .. text .. (i < n and "  " or "")
		end

		return out, cells
	end

	local out = { header = (line(labels)), lines = {}, cells = {} }
	for r, row in ipairs(rows) do
		out.lines[r], out.cells[r] = line(row)
	end

	return out
end

return M
