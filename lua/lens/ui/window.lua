local M = {}

local PLAIN = {
	number = false,
	relativenumber = false,
	signcolumn = "no",
	foldcolumn = "0",
	statuscolumn = "",
	colorcolumn = "",
	spell = false,
	list = false,
	cursorline = true,
	winfixbuf = true,
	fillchars = "eob: ",
}

---@param opts { name?: string, filetype?: string, wipe?: boolean }
---@return integer
function M.buffer(opts)
	local buf = vim.api.nvim_create_buf(false, true)
	if opts.name then
		local old = vim.fn.bufnr(opts.name)
		if old ~= -1 then
			vim.api.nvim_buf_delete(old, { force = true })
		end
		vim.api.nvim_buf_set_name(buf, opts.name)
	end

	vim.bo[buf].bufhidden = opts.wipe and "wipe" or "hide"
	vim.bo[buf].undolevels = -1
	vim.bo[buf].modifiable = false
	if opts.filetype then
		vim.bo[buf].filetype = opts.filetype
	end

	return buf
end

---@param win integer
---@param options table<string, any>
function M.options(win, options)
	for name, value in pairs(options) do
		vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
	end
end

---@param buf integer
---@param config table
---@param options? table<string, any>
---@return integer
function M.open(buf, config, options)
	local win = vim.api.nvim_open_win(buf, false, config)
	M.options(win, options or {})

	return win
end

---@param options table<string, any>
---@return table<string, any>
function M.plain(options)
	return vim.tbl_extend("force", PLAIN, options)
end

return M
