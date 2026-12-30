-- Parses KQL, Kibana's query language, into a tree: https://www.elastic.co/docs/reference/query-languages/kql
--
-- Usage:
--   kql.parse(query)   the query as nested tables, or nil and an error
--
-- Every part of the query is a table, its kind says what it checks:
--   match    field: value
--   range    field >= value
--   exists   field: *
--   not      its item must not match
--   and/or   all or one of its items match
--
-- Examples:
--   kql.parse("level: error")
--     { kind = "match", field = "level", value = "error" }
--   kql.parse("level: error and not service: api")
--     {
--       kind = "and",
--       items = {
--         { kind = "match", field = "level", value = "error" },
--         { kind = "not", item = { kind = "match", field = "service", value = "api" } },
--       },
--     }

local M = {}

---@class LensQueryNode
---@field kind "and"|"or"|"not"|"match"|"range"|"exists"
---@field items? LensQueryNode[] and/or
---@field item? LensQueryNode not
---@field field? string match/range/exists; nil means free text
---@field value? string
---@field phrase? boolean quoted value
---@field wildcard? boolean value contains *
---@field op? ">"|">="|"<"|"<=" range

local SPECIAL = '[%s%(%):<>"{}]'

---Splits a query into words, quoted strings, brackets and operators.
---@param s string
---@return { type: string, value?: string, wildcard?: boolean, pos: integer }[]|nil tokens
---@return string|nil err
local function tokenize(s)
	local tokens = {}
	local i, n = 1, #s
	while i <= n do
		local c = s:sub(i, i)
		if c:match("%s") then
			i = i + 1
		elseif c == "(" or c == ")" or c == ":" then
			tokens[#tokens + 1] = { type = c, pos = i }
			i = i + 1
		elseif c == "<" or c == ">" then
			local op = s:sub(i + 1, i + 1) == "=" and (c .. "=") or c
			tokens[#tokens + 1] = { type = "range", value = op, pos = i }
			i = i + #op
		elseif c == '"' then
			local buf, j, closed = {}, i + 1, false
			while j <= n do
				local d = s:sub(j, j)
				if d == "\\" and j < n then
					buf[#buf + 1] = s:sub(j + 1, j + 1)
					j = j + 2
				elseif d == '"' then
					closed = true
					j = j + 1
					break
				else
					buf[#buf + 1] = d
					j = j + 1
				end
			end
			if not closed then
				return nil, string.format("unclosed quote at column %d", i)
			end
			tokens[#tokens + 1] = { type = "string", value = table.concat(buf), pos = i }
			i = j
		elseif c == "{" or c == "}" then
			return nil, "nested field queries ({ }) are not supported"
		else
			local buf, j, wildcard, escaped = {}, i, false, false
			while j <= n do
				local d = s:sub(j, j)
				if d == "\\" and j < n then
					buf[#buf + 1] = s:sub(j + 1, j + 1)
					escaped = true
					j = j + 2
				elseif d:match(SPECIAL) then
					break
				else
					wildcard = wildcard or d == "*"
					buf[#buf + 1] = d
					j = j + 1
				end
			end
			local word = table.concat(buf)
			local lower = word:lower()
			local keyword = not escaped and (lower == "and" or lower == "or" or lower == "not")
			tokens[#tokens + 1] = { type = keyword and lower or "word", value = word, wildcard = wildcard, pos = i }
			i = j
		end
	end
	return tokens
end

---Turns tokens into nested tables. A syntax error throws { lens = true, msg = "..." }.
---@param tokens table[]
---@return LensQueryNode
local function parse_tokens(tokens)
	local i = 1
	local or_expr

	local function peek(offset)
		return tokens[i + (offset or 0)]
	end

	local function take()
		local tok = tokens[i]
		i = i + 1
		return tok
	end

	local function fail(msg)
		local tok = peek()
		-- A table, so parse() can tell syntax errors from bugs.
		-- selene: allow(incorrect_standard_library_use)
		error(
			{ lens = true, msg = tok and string.format("%s at column %d", msg, tok.pos) or (msg .. " at end of query") },
			0
		)
	end

	local function expect(kind)
		local tok = peek()
		if not tok or tok.type ~= kind then
			fail("expected '" .. kind .. "'")
		end
		return take()
	end

	local function value()
		local tok = peek()
		if tok and tok.type == "string" then
			take()
			return { value = tok.value, phrase = true }
		end
		if not tok or tok.type ~= "word" then
			fail("expected a value")
		end
		local words, wildcard = {}, false
		while true do
			local t = peek()
			if not t or t.type ~= "word" then
				break
			end
			-- "a:b c:d" reads as two clauses, not the value "b c".
			local after = peek(1)
			if #words > 0 and after and (after.type == ":" or after.type == "range") then
				break
			end
			take()
			words[#words + 1] = t.value
			wildcard = wildcard or t.wildcard
		end
		return { value = table.concat(words, " "), wildcard = wildcard }
	end

	local function primary(field)
		local tok = peek()
		if not tok then
			fail("expected a value")
		end
		if tok.type == "(" then
			take()
			local node = or_expr(field)
			expect(")")
			return node
		end
		if not field and tok.type == "word" then
			local after = peek(1)
			if after and after.type == ":" then
				take()
				take()
				local v = peek()
				if v and v.type == "word" and v.value == "*" and v.wildcard then
					take()
					return { kind = "exists", field = tok.value }
				end
				return primary(tok.value)
			elseif after and after.type == "range" then
				take()
				take()
				local val = value()
				return { kind = "range", field = tok.value, op = after.value, value = val.value }
			end
		end
		local val = value()
		return { kind = "match", field = field, value = val.value, phrase = val.phrase, wildcard = val.wildcard }
	end

	local function not_expr(field)
		local tok = peek()
		if tok and tok.type == "not" then
			take()
			return { kind = "not", item = not_expr(field) }
		end
		return primary(field)
	end

	local function and_expr(field)
		local items = { not_expr(field) }
		while true do
			local tok = peek()
			if not tok or tok.type == "or" or tok.type == ")" then
				break
			end
			if tok.type == "and" then
				take()
			end
			-- Anything else is an implicit "and", which plain KQL rejects.
			items[#items + 1] = not_expr(field)
		end
		return #items == 1 and items[1] or { kind = "and", items = items }
	end

	function or_expr(field)
		local items = { and_expr(field) }
		while peek() and peek().type == "or" do
			take()
			items[#items + 1] = and_expr(field)
		end
		return #items == 1 and items[1] or { kind = "or", items = items }
	end

	local node = or_expr(nil)
	if peek() then
		fail("unexpected '" .. (peek().value or peek().type) .. "'")
	end
	return node
end

---@param query string
---@return LensQueryNode|nil node nil for an empty query
---@return string|nil err
function M.parse(query)
	query = vim.trim(query)
	if query == "" then
		return nil, nil
	end
	local tokens, err = tokenize(query)
	if not tokens then
		return nil, err
	end
	local ok, result = pcall(parse_tokens, tokens)
	if ok then
		return result, nil
	end
	local failure = result --[[@as any]]
	if type(failure) == "table" and failure.lens then
		return nil, failure.msg
	end
	error(failure, 0)
end

return M
