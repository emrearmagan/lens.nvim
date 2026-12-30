local M = {}

---@param name string
---@return string
local function path(name)
	return vim.fs.joinpath(vim.fn.stdpath("data"), "lens", name)
end

---@param name string
---@return any
function M.read(name)
	local file = path(name)
	if vim.fn.filereadable(file) == 0 then
		return nil
	end

	local ok, value = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"), { luanil = { object = true } })
	return ok and value or nil
end

---Writes next to the file and renames, so a crash never leaves half a file.
---@param name string
---@param value any
function M.write(name, value)
	local file = path(name)
	vim.fn.mkdir(vim.fs.dirname(file), "p")

	local tmp = file .. ".tmp"
	if vim.fn.writefile({ vim.json.encode(value) }, tmp) == 0 then
		vim.uv.fs_rename(tmp, file)
	end
end

return M
