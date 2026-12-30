-- Searches records in Lua with KQL: filter, sort by time, cut one page.
--
-- Usage:
--   search.filter(records, req)   the records that match req, in their order
--   search.run(records, req)      one page of the records that match req, or nil and an error
--
-- Example:
--   search.run(records, { query = "level: error", filters = {}, range = {}, sort = "desc", size = 100 })
--   → { records = { the newest 100 }, total = 120, next = 100 }
local kql = require("lens.core.languages.kql_parser")
local record = require("lens.core.logs.record")
local time = require("lens.core.logs.time")

local M = {}

---A value as lowercase text.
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

---All values of a record in one lowercase string.
---@param rec LensRecord
---@return string
local function haystack(rec)
	local parts = {}
	for _, v in pairs(rec.fields) do
		parts[#parts + 1] = lower(v)
	end
	return table.concat(parts, "\n")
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

---Is `word` in `s` as a whole word?
---@param s string
---@param word string
---@return boolean
local function has_word(s, word)
	local init = 1
	while true do
		local a, b = s:find(word, init, true)
		if not a then
			return false
		end
		local before = a > 1 and s:sub(a - 1, a - 1) or ""
		local after = s:sub(b + 1, b + 1)
		if not before:match("[%w_]") and not after:match("[%w_]") then
			return true
		end
		init = a + 1
	end
end

---Does one value match a `field: value` part of the query?
---@param v any
---@param node LensQueryNode
---@return boolean
local function value_matches(v, node)
	local s = lower(v)
	local want = node.value:lower()
	if node.phrase then
		return s:find(want, 1, true) ~= nil
	end
	if node.wildcard then
		local pat = glob(want)
		if s:match(pat) then
			return true
		end
		for word in s:gmatch("%S+") do
			if word:match(pat) then
				return true
			end
		end
		return false
	end
	if type(v) == "number" and tonumber(want) then
		return v == tonumber(want)
	end
	-- Unquoted words match any of them, like Kibana.
	for word in want:gmatch("%S+") do
		if has_word(s, word) then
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

---Does the record match the query? An empty query matches everything.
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
	if node.field == nil then
		local hay = haystack(rec)
		local want = node.value:lower()
		if node.phrase then
			return hay:find(want, 1, true) ~= nil
		end
		for word in want:gmatch("%S+") do
			if node.wildcard and word:find("*", 1, true) then
				local pat = glob(word):sub(2, -2):gsub("%.%*", "%%S*")
				if hay:find(pat) then
					return true
				end
			elseif hay:find(word, 1, true) then
				return true
			end
		end
		return false
	end
	for _, v in ipairs(values_of(rec, node.field)) do
		if value_matches(v, node) then
			return true
		end
	end
	return false
end

---Does the record pass the filter? A filter without a value only needs the field.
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

---Sorts by time. Records without a time stick to the one before them, and equal times
---keep their order, so lines that belong together stay together.
---@param records LensRecord[]
---@param order "asc"|"desc"
local function sort(records, order)
	local keys, last = {}, 0
	for i, rec in ipairs(records) do
		last = rec.time or last
		keys[rec] = { last, i }
	end
	local asc = order == "asc"
	table.sort(records, function(a, b)
		local ka, kb = keys[a], keys[b]
		local i = ka[1] ~= kb[1] and 1 or 2
		if asc then
			return ka[i] < kb[i]
		end
		return ka[i] > kb[i]
	end)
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
	sort(matched, req.sort)
	local from = req.cursor or 0
	local to = from + req.size
	return {
		records = vim.list_slice(matched, from + 1, math.min(to, #matched)),
		total = #matched,
		next = to < #matched and to or nil,
	}
end

return M
