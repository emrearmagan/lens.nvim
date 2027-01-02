-- Writes to lens.log in stdpath("log"), open it with :log lens. Needs Neovim 0.13, older versions write nothing.
--
-- Usage:
--   logger.info(message, context)    context is a table of extra values
--   logger.error(message, context)
--   logger.clear()                   empty the log
--   logger.path                      the log file

local M = {}

M.path = vim.fs.joinpath(vim.fn.stdpath("log"), "lens.log")

local LEVELS = { [vim.log.levels.INFO] = "INFO", [vim.log.levels.ERROR] = "ERROR" }

local MASKS = {
	{ "%f[%w+.-](%a[%w+.-]*://)[^/@%s]+@", "%1***@" }, -- user:password@ in URLs
	{ "([?&][^?=&#%s]+=)[^&#%s]+", "%1***" }, -- URL query values
	{ "(Bearer%s+)[^%s\"',}]+", "%1***" },
	{ "(Basic%s+)[^%s\"',}]+", "%1***" },
	{ "(ApiKey%s+)[^%s\"',}]+", "%1***" },
	{ "([Aa]uthorization:%s*%a+%s+)[^%s\"',}]+", "%1***" },
}
local SECRET_KEYS = { "token", "secret", "password", "authorization", "cookie", "api_key", "apikey" }

---@param key string
---@return boolean
local function is_secret(key)
	key = key:lower()
	for _, word in ipairs(SECRET_KEYS) do
		if key:find(word, 1, true) then
			return true
		end
	end
	return false
end

---@param line string
---@return string
local function mask(line)
	for _, rule in ipairs(MASKS) do
		line = line:gsub(rule[1], rule[2])
	end
	-- access_token = "...", "token":"..."
	line = line:gsub("%f[%w_%-]([%w_%-]+)([\"']?%]?%s*[:=]%s*)([\"'])(.-)%3", function(key, separator, quote)
		if is_secret(key) then
			return key .. separator .. quote .. "***" .. quote
		end
	end)
	-- token=..., api_key: ...
	return (
		line:gsub("%f[%w_%-]([%w_%-]+)(%s*[:=]%s*)([^%s\"',}&]+)", function(key, separator)
			if is_secret(key) then
				return key .. separator .. "***"
			end
		end)
	)
end

---@param value any
---@return string
local function to_text(value)
	local text = type(value) == "string" and value or vim.inspect(value)
	return vim.trim((text:gsub("%s+", " ")))
end

---@param level string
---@param message any
---@param context table|nil
---@return string
local function format(level, message, context)
	local line = string.format("%s [%s] %s", os.date("%Y-%m-%dT%H:%M:%S"), level, to_text(message))
	local parts = {}
	for key, value in pairs(context or {}) do
		parts[#parts + 1] = to_text(key) .. "=" .. to_text(value)
	end
	table.sort(parts)
	if #parts > 0 then
		line = line .. " | " .. table.concat(parts, ", ")
	end
	return mask(line) .. "\n"
end

-- Needs Neovim 0.13, older versions write nothing.
local log = vim.log.new
	and vim.log.new({
		name = "lens",
		level = vim.log.levels.INFO,
		format_func = function(_, level, message, context)
			return format(LEVELS[level], message, context)
		end,
	})

-- vim.log never rotates, so keep one old file around past 1 MB.
local stat = vim.uv.fs_stat(M.path)
if stat and stat.size > 1024 * 1024 then
	vim.uv.fs_rename(M.path, M.path .. ".old")
end

---@param message any
---@param context table|nil
function M.info(message, context)
	if log then
		log.info(message, context)
	end
end

---@param message any
---@param context table|nil
function M.error(message, context)
	if log then
		log.error(message, context)
	end
end

function M.clear()
	local file = io.open(M.path, "w")
	if file then
		file:close()
	end
	os.remove(M.path .. ".old")
end

return M
