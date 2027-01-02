local M = {}

---@return string
local function dir()
	return vim.fs.joinpath(vim.fn.stdpath("data"), "lens")
end

---@param name string
---@return string
local function path(name)
	return vim.fs.joinpath(dir(), name)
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

function M.clear()
	vim.fn.delete(dir(), "rf")
end

---Writes next to the file and renames, so a crash never leaves half a file.
---@param name string
---@param value any
function M.write(name, value)
	local file = path(name)
	vim.fn.mkdir(vim.fs.dirname(file), "p")

	local tmp = file .. ".tmp"
	-- Only you can read it, queries can hold private values.
	local fd = vim.uv.fs_open(tmp, "w", tonumber("600", 8))
	if fd then
		local written = vim.uv.fs_write(fd, vim.json.encode(value))
		vim.uv.fs_close(fd)
		if written then
			vim.uv.fs_rename(tmp, file)
		end
	end
end

return M
