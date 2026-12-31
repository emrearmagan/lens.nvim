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

---@return table<string, table>
local function groups()
	local text = fg("Normal")
	local muted = fg("Comment") or fg("NonText")
	local accent = fg("Function") or fg("Identifier")
	local info = fg("DiagnosticInfo") or accent
	local warn = fg("DiagnosticWarn") or fg("WarningMsg")
	local err = fg("DiagnosticError") or fg("ErrorMsg")
	local ok = fg("DiagnosticOk") or fg("String")
	local footer = bg("StatusLine") or bg("Pmenu")

	return {
		LensMuted = { fg = muted },
		LensAccent = { fg = accent },
		LensInfo = { fg = info },
		LensWarn = { fg = warn },
		LensError = { fg = err },
		LensMatch = { link = "Search" },
		LensStrike = { fg = muted, strikethrough = true },
		LensFooter = { fg = text, bg = footer },
		LensFooterMuted = { fg = muted, bg = footer },
		LensFooterActive = { fg = text, bg = footer, bold = true },
		LensFooterSuccess = { fg = ok, bg = footer },
		LensFooterWarn = { fg = warn, bg = footer },
		LensFooterError = { fg = err, bg = footer },
	}
end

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

---@param filter LensFilter
---@return string
function M.filter(filter)
	return filter.negate and "LensStrike" or "LensAccent"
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
