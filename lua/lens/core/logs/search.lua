-- Searches records in Lua with KQL: filter, sort by time, cut one page.
--
-- Usage:
--   search.filter(records, req)   the records that match req, in their order
--   search.run(records, req)      one page of the records that match req, or nil and an error
--   search.histogram(records, req, step)   how many records match req, per step ms
--
-- Example:
--   search.run(records, { query = "level: error", filters = {}, range = {}, sort = "desc", size = 100 })
--   → { records = { the newest 100 }, total = 120, next = 100 }
local kql = require("lens.core.languages.kql_parser")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")
local util = require("lens.core.util")

local M = {}

---@param value any
---@return string
local function lower(value)
	return record.tostring(value):lower()
end

---KQL wildcard to an anchored, case-insensitive Lua pattern.
---@param value string
---@return string
local function glob(value)
	local escaped = value:lower():gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*")
	return "^" .. escaped .. "$"
end

---The values of a field. A * in the name matches many fields, a list gives many values.
---@param rec LensRecord
---@param field string
---@return any[]
local function values_of(rec, field)
	local out = {}
	local function add(v)
		if v == nil or v == vim.NIL then
			return
		end
		if type(v) == "table" and vim.islist(v) then
			vim.list_extend(out, v)
		else
			out[#out + 1] = v
		end
	end
	if field:find("*", 1, true) then
		local pat = glob(field)
		for k, v in pairs(rec.fields) do
			if k:lower():match(pat) then
				add(v)
			end
		end
	else
		add(rec.fields[field])
	end
	return out
end

---@param v any
---@param node LensQueryNode
---@return boolean
local function value_matches(v, node)
	if type(v) == "number" and not node.phrase and tonumber(node.value) then
		return v == tonumber(node.value)
	end

	-- Unquoted words match any of them.
	local s = record.tostring(v)
	for _, pat in ipairs(M.patterns(node)) do
		if s:find(pat) then
			return true
		end
	end
	return false
end

local function compare(a, op, b)
	if op == ">" then
		return a > b
	elseif op == ">=" then
		return a >= b
	elseif op == "<" then
		return a < b
	end
	return a <= b
end

---Compares as numbers, else as times, else as text.
local function range_matches(v, node)
	local a, b = tonumber(v), tonumber(node.value)
	if a and b then
		return compare(a, node.op, b)
	end
	local ta, tb = time.parse(v), time.parse(node.value)
	if ta and tb then
		return compare(ta, node.op, tb)
	end
	return compare(lower(v), node.op, node.value:lower())
end

---An empty query matches everything.
---@param rec LensRecord
---@param node LensQueryNode|nil
---@return boolean
local function matches(rec, node)
	if node == nil then
		return true
	end
	local kind = node.kind
	if kind == "and" then
		for _, item in ipairs(node.items) do
			if not matches(rec, item) then
				return false
			end
		end
		return true
	elseif kind == "or" then
		for _, item in ipairs(node.items) do
			if matches(rec, item) then
				return true
			end
		end
		return false
	elseif kind == "not" then
		return not matches(rec, node.item)
	elseif kind == "exists" then
		return #values_of(rec, node.field) > 0
	elseif kind == "range" then
		for _, v in ipairs(values_of(rec, node.field)) do
			if range_matches(v, node) then
				return true
			end
		end
		return false
	end
	for _, v in ipairs(values_of(rec, node.field or "*")) do
		if value_matches(v, node) then
			return true
		end
	end
	return false
end

---A filter without a value only needs the field.
---@param rec LensRecord
---@param filter LensFilter
---@return boolean
local function filter_matches(rec, filter)
	local vals = values_of(rec, filter.field)
	local hit = false
	if filter.value == nil then
		hit = #vals > 0
	else
		local want = lower(filter.value)
		for _, v in ipairs(vals) do
			if lower(v) == want then
				hit = true
				break
			end
		end
	end
	if filter.negate then
		return not hit
	end
	return hit
end

---The records that match the query, filters and range of req, in their order.
---Records without a time pass the range.
---@param records LensRecord[]
---@param req LensRequest
---@return LensRecord[]|nil
---@return string|nil err
function M.filter(records, req)
	local node, err = kql.parse(req.query)
	if err then
		return nil, err
	end
	local range = req.range or {}
	local out = {}
	for _, rec in ipairs(records) do
		local ok = true
		if rec.time and ((range.from and rec.time < range.from) or (range.to and rec.time > range.to)) then
			ok = false
		end
		if ok then
			for _, f in ipairs(req.filters) do
				if not filter_matches(rec, f) then
					ok = false
					break
				end
			end
		end
		if ok and matches(rec, node) then
			out[#out + 1] = rec
		end
	end
	return out, nil
end

---One page of the matching records, sorted by time.
---@param records LensRecord[]
---@param req LensRequest
---@return LensResult|nil
---@return string|nil err
function M.run(records, req)
	local matched, err = M.filter(records, req)
	if not matched then
		return nil, err
	end
	record.sort(matched, req.sort)
	local from = req.cursor or 0
	local to = from + req.size
	return {
		records = vim.list_slice(matched, from + 1, math.min(to, #matched)),
		total = #matched,
		next = to < #matched and to or nil,
	}
end

---@param records LensRecord[]
---@param req LensRequest
---@param step integer
---@return LensBucket[]|nil
---@return string|nil err
function M.histogram(records, req, step)
	local matched, err = M.filter(records, req)
	if not matched then
		return nil, err
	end

	local counts = {}
	for _, rec in ipairs(matched) do
		if rec.time then
			local start = rec.time - rec.time % step
			counts[start] = (counts[start] or 0) + 1
		end
	end

	local out = {}
	for start, count in pairs(counts) do
		out[#out + 1] = { time = start, count = count }
	end
	table.sort(out, function(a, b)
		return a.time < b.time
	end)
	return out
end

---Patterns for the text of a match node, in any case. Words match whole words, so watch finds
---file-watch but not watching, and a * stands for more of the word. A phrase keeps its words in order.
---@param node LensQueryNode
---@return string[]
function M.patterns(node)
	if node.phrase then
		local words = {}
		for word in node.value:gmatch("[%w_]+") do
			words[#words + 1] = util.caseless(word)
		end
		return { "%f[%w_]" .. table.concat(words, "[^%w_]+") .. "%f[^%w_]" }
	end

	local out = {}
	for word in node.value:gmatch("%S+") do
		local pat = util.caseless(word)
		if node.wildcard then
			pat = pat:gsub("%%%*", "[%%w_]*")
		end
		if word:find("^[%w_]") then
			pat = "%f[%w_]" .. pat
		end
		if word:find("[%w_]$") then
			pat = pat .. "%f[^%w_]"
		end
		out[#out + 1] = pat
	end
	return out
end

return M
