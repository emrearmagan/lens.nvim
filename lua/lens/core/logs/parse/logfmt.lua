-- Reads logfmt. The line has to start with key=value and have at least two pairs.
--
-- Examples:
--   time=... level=error msg="db down" retry=3   time, level, msg, retry
--   level=info msg=started debug                 level, msg, debug = true

---Reads a quoted value, with \" and \n escapes.
---@param s string
---@param pos integer position after the opening quote
---@return string|nil value
---@return integer pos after the closing quote
local function quoted(s, pos)
	local out = {}
	while pos <= #s do
		local c = s:sub(pos, pos)
		if c == "\\" then
			local n = s:sub(pos + 1, pos + 1)
			out[#out + 1] = n == "n" and "\n" or n == "t" and "\t" or n
			pos = pos + 2
		elseif c == '"' then
			return table.concat(out), pos + 1
		else
			out[#out + 1] = c
			pos = pos + 1
		end
	end
	return nil, pos
end

---@param line string
---@return LensFields|nil
return function(line)
	local out, pairs_found, pos = {}, 0, 1
	while true do
		pos = line:find("%S", pos)
		if not pos then
			break
		end
		local key, after = line:match("^([%w_%.%-@/]+)=()", pos)
		if not key then
			if pairs_found == 0 then
				return nil
			end
			-- A word without a value is a flag.
			local word, next_pos = line:match("^([%w_%.%-@/]+)()", pos)
			if not word then
				return nil
			end
			out[word] = true
			pos = next_pos
		else
			local value
			if line:sub(after, after) == '"' then
				value, pos = quoted(line, after + 1)
				if value == nil then
					return nil
				end
			else
				value, pos = line:match("^(%S*)()", after)
			end
			out[key] = value
			pairs_found = pairs_found + 1
		end
	end
	return pairs_found >= 2 and out or nil
end
