local util = require("lens.ui.util")

local M = {}

local MAX_WIDTH = 40
local MIN_LAST = 10

---@class LensTable
---@field header string
---@field lines string[]
---@field cells { from: integer, to: integer }[][] Byte ranges

---@param columns { label: string, width?: integer }[]
---@param rows string[][]
---@param width integer
---@return LensTable
function M.render(columns, rows, width)
	local n = #columns
	local widths, mins = {}, {}
	-- One space of margin, two between columns.
	local used = 1 + 2 * (n - 1) + MIN_LAST
	for i = 1, n - 1 do
		local col = columns[i]
		local w = col.width or util.width(col.label)
		if not col.width then
			for _, row in ipairs(rows) do
				w = math.max(w, util.width(row[i]))
			end
			w = math.min(w, MAX_WIDTH)
		end
		widths[i] = w
		mins[i] = col.width or math.min(util.width(col.label), w)
		used = used + w
	end

	while used > width do
		local widest
		for i = 1, n - 1 do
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

	widths[n] = math.max(MIN_LAST, width - used + MIN_LAST)

	local function line(texts)
		local out, cells = " ", {}
		for i = 1, n do
			local text = i == n and util.truncate(texts[i], widths[i]) or util.pad(texts[i], widths[i])
			cells[i] = { from = #out, to = #out + #text }
			out = out .. text .. (i < n and "  " or "")
		end

		return out, cells
	end

	local labels = vim.tbl_map(function(col)
		return col.label
	end, columns)
	local out = { header = (line(labels)), lines = {}, cells = {} }
	for r, row in ipairs(rows) do
		out.lines[r], out.cells[r] = line(row)
	end

	return out
end

return M
