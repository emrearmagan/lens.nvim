local completion = require("lens.completion")
local record = require("lens.core.logs.record")
local util = require("lens.core.util")

local M = {}

---@param value any
---@param always? boolean Quote plain values too
---@return string
local function quote(value, always)
	local s = record.tostring(value)
	if always or s == "" or s:find('[%s"():<>{}\\]') then
		return util.quote(s)
	end

	return s
end

---Fields, their values and keywords that fit the word under the cursor.
---With KQL and a record with level = "error": "lev" gives { "level:" }, "level:e" gives { "level:error" }.
---@param ctx { language: LensLanguage, records: LensRecord[], known: { name: string, type?: string }[] }
---@param arglead string Word under the cursor
---@param before string Query text before the cursor
---@return string[]
function M.candidates(ctx, arglead, before)
	local language = ctx.language
	local sep = language.separator
	local out = {}

	-- Keep what opens the word, like the "{" in {app="api"} or the "(" in (level:error)
	local open, word = arglead:match("^([{(%-]*)(.*)$")

	---@param field string
	---@param prefix string Typed part of the value
	---@param lead string Text before each value
	local function values(field, prefix, lead)
		for _, v in ipairs(record.top(ctx.records, field)) do
			if completion.matches(v.label, prefix) then
				out[#out + 1] = lead .. quote(v.value, language.quote)
			end
		end

		return out
	end

	-- "field:val" in one word
	local field, prefix = word:match("^([%w_%.@%-]+)" .. sep .. "(.*)$")
	if field then
		return values(field, prefix:gsub('^"', ""), open .. field .. sep)
	end

	-- "field: val" with a space after the separator
	local typed = before:sub(1, #before - #arglead)
	local prev = typed:match("([%w_%.@%-]+)%s*" .. sep .. "%s*$")
	if prev then
		return values(prev, word:gsub('^"', ""), open)
	end

	for _, f in ipairs(record.fields(ctx.records, ctx.known)) do
		if completion.matches(f.name, word) then
			out[#out + 1] = open .. f.name .. sep
		end
	end

	for _, keyword in ipairs(language.keywords) do
		if completion.matches(keyword, word) then
			out[#out + 1] = open .. keyword
		end
	end

	return out
end

return M
