local M = {}

---@type table<string, string>
local custom = {}

---@param value integer|nil
---@return string|nil
local function color(value)
	if value then
		return string.format("#%06x", value)
	end
end

---@param name string
---@return string|nil
local function fg(name)
	return color(vim.api.nvim_get_hl(0, { name = name, link = false }).fg)
end

---@param name string
---@return string|nil
local function bg(name)
	return color(vim.api.nvim_get_hl(0, { name = name, link = false }).bg)
end

---Four colors from the colorscheme. The statusline draws on its own background, so it gets its own copies.
---@return table<string, table>
local function groups()
	local muted = fg("Comment") or fg("NonText")
	local accent = fg("Function") or fg("Identifier")
	local warn = fg("DiagnosticWarn") or fg("WarningMsg")
	local err = fg("DiagnosticError") or fg("ErrorMsg")
	local footer = bg("StatusLine") or bg("Pmenu")

	return {
		LensMuted = { fg = muted },
		LensAccent = { fg = accent },
		LensWarn = { fg = warn },
		LensError = { fg = err },
		LensMatch = { bold = true, underline = true },
		LensFooterMuted = { fg = muted, bg = footer },
		LensFooterAccent = { fg = accent, bg = footer },
		LensFooterWarn = { fg = warn, bg = footer },
		LensFooterError = { fg = err, bg = footer },
	}
end

---A group that colors text `hex`, like "#ff8800". It is made on first use and set again after a colorscheme change.
---@param hex string
---@return string
function M.color(hex)
	local name = "LensColor_" .. hex:gsub("#", "")
	if not custom[name] then
		custom[name] = hex
		vim.api.nvim_set_hl(0, name, { fg = hex, default = true })
	end

	return name
end

function M.setup()
	for name, opts in pairs(groups()) do
		opts.default = true
		vim.api.nvim_set_hl(0, name, opts)
	end

	for name, hex in pairs(custom) do
		vim.api.nvim_set_hl(0, name, { fg = hex, default = true })
	end
end

return M
