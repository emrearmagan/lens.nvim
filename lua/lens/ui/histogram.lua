local M = {}

local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

---@class LensHistogramBar
---@field from integer
---@field to integer
---@field count integer

---@param bars LensHistogramBar[]
---@param width integer
---@return integer
local function columns(bars, width)
	return math.max(1, math.floor(width / #bars))
end

---@param range { from: integer, to: integer }
---@param width integer
---@return integer
function M.step(range, width)
	return math.max(1, math.ceil((range.to - range.from) / (width - 1) / 1000)) * 1000
end

---@param buckets LensBucket[]
---@param range { from: integer, to: integer }
---@param step integer
---@return LensHistogramBar[]
function M.bars(buckets, range, step)
	local from = range.from - range.from % step
	local bars = {}
	for i = 1, math.ceil((range.to - from) / step) do
		bars[i] = { from = from + (i - 1) * step, to = from + i * step, count = 0 }
	end

	for _, bucket in ipairs(buckets) do
		local bar = bars[math.floor((bucket.time - from) / step) + 1]
		if bar then
			bar.count = bar.count + bucket.count
		end
	end
	return bars
end

---@param bars LensHistogramBar[]
---@param width integer
---@return string
function M.render(bars, width)
	local max = 0
	for _, bar in ipairs(bars) do
		max = math.max(max, bar.count)
	end

	local size = columns(bars, width)
	local chars = {}
	for i = 1, math.min(#bars, width) do
		local n = bars[i].count
		chars[i] = string.rep(n == 0 and " " or BARS[math.ceil(n / max * #BARS)], size)
	end
	return table.concat(chars)
end

---@param bars LensHistogramBar[]
---@param width integer
---@param a integer 1-based screen column in the line
---@param b integer 1-based screen column in the line
---@return LensHistogramBar|nil
function M.pick(bars, width, a, b)
	local size = columns(bars, width)
	local first = math.max(math.ceil(math.min(a, b) / size), 1)
	local last = math.min(math.ceil(math.max(a, b) / size), #bars)
	if first > last then
		return nil
	end

	local count = 0
	for i = first, last do
		count = count + bars[i].count
	end
	return { from = bars[first].from, to = bars[last].to, count = count }
end

return M
