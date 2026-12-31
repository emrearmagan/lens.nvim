-- Helpers for log records.
--
-- Usage:
--   record.flatten(doc)             nested JSON to dotted keys like http.status
--   record.tostring(value)          a field value as text
--   record.fields(records, known)   every field and how many records have it
--   record.top(records, field)      values of a field, most common first
--   record.columns(records)         guess good columns from the fields
--   record.value(rec, name)         a field, falling back to the log's own level or message field
--   record.sort(records, order)     sorts by time, "asc" or "desc"

local M = {}

-- The level and message fields columns look for, in this order.
local LEVELS = { "log.level", "level", "severity", "lvl" }
local MESSAGES = { "message", "msg", "_msg", "log", "line" }

-- Ways people spell a level, and the level they mean.
M.LEVEL_WORDS = {
	trace = "trace",
	trc = "trace",
	verbose = "trace",
	finest = "trace",
	finer = "trace",
	debug = "debug",
	dbg = "debug",
	debu = "debug",
	fine = "debug",
	info = "info",
	inf = "info",
	information = "info",
	informational = "info",
	notice = "info",
	warn = "warn",
	warning = "warn",
	wrn = "warn",
	error = "error",
	err = "error",
	eror = "error",
	erro = "error",
	severe = "error",
	fatal = "fatal",
	crit = "fatal",
	critical = "fatal",
	alert = "fatal",
	emerg = "fatal",
	emergency = "fatal",
	panic = "fatal",
	dpanic = "fatal",
}

---Flattens a decoded JSON object: { http = { status = 200 } } becomes { ["http.status"] = 200 }.
---Lists stay as they are.
---@param value table<string, any> Decoded JSON object
---@param prefix? string
---@param out? LensFields
---@return LensFields
function M.flatten(value, prefix, out)
	out = out or {}
	for k, v in pairs(value) do
		local key = prefix and (prefix .. "." .. tostring(k)) or tostring(k)
		if type(v) == "table" and next(v) ~= nil and not vim.islist(v) then
			M.flatten(v, key, out)
		else
			out[key] = v
		end
	end
	return out
end

---Turns a field value into text. JSON null becomes "null", lists and objects become JSON.
---@param value any
---@return string
function M.tostring(value)
	if value == nil or value == vim.NIL then
		return "null"
	end
	if type(value) == "table" then
		local ok, encoded = pcall(vim.json.encode, value)
		return ok and encoded or vim.inspect(value)
	end
	return tostring(value)
end

---Lists every field the records have and counts how many records have it.
---Known names no record has get a count of 0.
---@param records LensRecord[]
---@param known? { name: string, type?: string }[] Names to list even when no record has them
---@return { name: string, type?: string, count: integer }[]
function M.fields(records, known)
	local list, by_name = {}, {}
	for _, rec in ipairs(records) do
		for name, value in pairs(rec.fields) do
			if value ~= vim.NIL then
				if not by_name[name] then
					by_name[name] = { name = name, count = 0 }
					list[#list + 1] = by_name[name]
				end
				by_name[name].count = by_name[name].count + 1
			end
		end
	end
	for _, f in ipairs(known or {}) do
		if by_name[f.name] then
			by_name[f.name].type = f.type
		else
			list[#list + 1] = { name = f.name, count = 0, type = f.type }
		end
	end
	table.sort(list, function(a, b)
		return a.name < b.name
	end)
	return list
end

---Counts the values of a field, most common first.
---@param records LensRecord[]
---@param field string
---@return { value: any, label: string, count: integer }[]
function M.top(records, field)
	local counts, sample = {}, {}
	for _, rec in ipairs(records) do
		local value = rec.fields[field]
		if value ~= nil and value ~= vim.NIL then
			local list = type(value) == "table" and vim.islist(value) and value or { value }
			-- Count a value once per record, so percentages never go over 100.
			local seen = {}
			for _, v in ipairs(list) do
				local label = M.tostring(v)
				if not seen[label] then
					seen[label] = true
					counts[label] = (counts[label] or 0) + 1
					sample[label] = v
				end
			end
		end
	end
	local out = {}
	for label, count in pairs(counts) do
		out[#out + 1] = { value = sample[label], label = label, count = count }
	end
	table.sort(out, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.label < b.label
	end)
	return out
end

---No message field? Then "document" shows all of them.
---@param records LensRecord[]
---@return string[]
function M.columns(records)
	local function first(names)
		for _, name in ipairs(names) do
			for _, rec in ipairs(records) do
				if rec.fields[name] ~= nil then
					return name
				end
			end
		end
	end

	local level = first(LEVELS)
	local message = first(MESSAGES) or "document"
	return level and { "time", level, message } or { "time", message }
end

---@param rec LensRecord
---@param name string
---@return any
function M.value(rec, name)
	local value = rec.fields[name]
	if value ~= nil then
		return value
	end
	local names = vim.tbl_contains(LEVELS, name) and LEVELS or vim.tbl_contains(MESSAGES, name) and MESSAGES or {}
	for _, other in ipairs(names) do
		if rec.fields[other] ~= nil then
			return rec.fields[other]
		end
	end
end

---Sorts by time. Records without a time stick to the one before them, and equal times
---keep their order, so lines that belong together stay together.
---@param records LensRecord[]
---@param order "asc"|"desc"
function M.sort(records, order)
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

return M
