local M = {}

---@class LensHighlight
---@field line integer 0-based
---@field col integer
---@field end_col integer
---@field group string
---@field priority? integer

---@param s string
---@return integer
function M.width(s)
	return vim.api.nvim_strwidth(s)
end

---@param s string
---@param width integer
---@return string
function M.truncate(s, width)
	if width <= 0 then
		return ""
	end

	if M.width(s) <= width then
		return s
	end

	if width <= 3 then
		return ("..."):sub(1, width)
	end

	local out = vim.fn.strcharpart(s, 0, width - 3)
	while M.width(out) > width - 3 do
		out = vim.fn.strcharpart(out, 0, vim.fn.strchars(out) - 1)
	end

	return out .. "..."
end

---@param s string
---@param width integer
---@return string
function M.pad(s, width)
	local w = M.width(s)
	if w > width then
		return M.truncate(s, width)
	end

	return s .. string.rep(" ", width - w)
end

---@param percent number
---@param width integer
---@return string
function M.bar(percent, width)
	return string.rep("-", math.max(1, math.floor(percent / 100 * width + 0.5)))
end

---@param n integer
---@return string
function M.number(n)
	local s = tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (s:gsub("^,", ""))
end

---@param s string
---@return string
function M.oneline(s)
	s = s:gsub("\r?\n%s*", " ⏎ "):gsub("\t", "  "):gsub("[%z\1-\8\11-\31\127]", "")
	return s
end

---@param text string
---@param width integer
---@return string[]
function M.wrap(text, width)
	width = math.max(width, 10)
	local out = {}
	local rest = text

	while M.width(rest) > width do
		local cut = vim.fn.strcharpart(rest, 0, width)
		local space = cut:match(".*()%s")
		if space and space > width / 2 then
			cut = rest:sub(1, space - 1)
		end
		out[#out + 1] = cut
		rest = rest:sub(#cut + 1):gsub("^%s+", "")
	end
	out[#out + 1] = rest

	return out
end

---@param buf integer
---@param ns integer
---@param lines string[]
---@param hls LensHighlight[]
function M.set(buf, ns, lines, hls)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end

	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.bo[buf].modified = false

	vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	for _, h in ipairs(hls) do
		-- Not strict: a span cut short by a narrow window just ends at the line end.
		vim.api.nvim_buf_set_extmark(buf, ns, h.line, h.col, {
			end_col = h.end_col,
			hl_group = h.group,
			priority = h.priority,
			strict = false,
		})
	end
end

---@param text string
function M.yank(text)
	vim.fn.setreg('"', text)
	pcall(vim.fn.setreg, "+", text)
end

---@param rec LensRecord
function M.yank_record(rec)
	M.yank(table.concat(M.json(type(rec.raw) == "table" and rec.raw or rec.fields), "\n"))
end

---@param value any
---@return string[] lines
---@return table<integer, string> paths
function M.json(value)
	local lines, paths = {}, {}
	local function walk(v, indent, prefix, path, last)
		local pad = string.rep("  ", indent)
		local comma = last and "" or ","

		if type(v) == "table" and next(v) ~= nil then
			local list = vim.islist(v)
			lines[#lines + 1] = pad .. prefix .. (list and "[" or "{")

			local keys = {}
			if list then
				for i = 1, #v do
					keys[i] = i
				end
			else
				for k in pairs(v) do
					keys[#keys + 1] = k
				end
				table.sort(keys, function(a, b)
					return tostring(a) < tostring(b)
				end)
			end

			for i, k in ipairs(keys) do
				local child = list and "" or (vim.json.encode(tostring(k)) .. ": ")
				local child_path = list and path or (path and (path .. "." .. k) or tostring(k))
				walk(v[k], indent + 1, child, child_path, i == #keys)
			end

			lines[#lines + 1] = pad .. (list and "]" or "}") .. comma
		else
			local text = type(v) == "table" and (vim.islist(v) and "[]" or "{}") or vim.json.encode(v)
			lines[#lines + 1] = pad .. prefix .. text .. comma
			paths[#lines] = path
		end
	end

	walk(value, 0, "", nil, true)
	return lines, paths
end

return M
