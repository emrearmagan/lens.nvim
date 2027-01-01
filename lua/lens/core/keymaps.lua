-- Keymaps from the config.
--
-- Usage:
--   keymaps.resolve("logs.follow")   the keys, nil when disabled
--   keymaps.hint("logs.follow")      " (F)" to show in hints, "" when disabled
--   keymaps.validate()               keys bound to two actions
--
-- Example:
--   require("lens").setup({ keymaps = { logs = { follow = { "F", "<C-f>" }, sort = false } } })
--   keymaps.resolve("logs.follow")   → { "F", "<C-f>" }
--   keymaps.resolve("logs.sort")     → nil

local config = require("lens.config")

---A key, a list of keys, or false to disable it.
---@alias LensKeymapValue string|string[]|false

---@class LensUIKeymaps
---@field help? LensKeymapValue
---@field close? LensKeymapValue
---@field select? LensKeymapValue
---@field next_view? LensKeymapValue
---@field previous_view? LensKeymapValue
---@field next_page? LensKeymapValue
---@field previous_page? LensKeymapValue
---@field first_page? LensKeymapValue
---@field refresh_view? LensKeymapValue
---@field search? LensKeymapValue
---@field copy? LensKeymapValue
---@field copy_record? LensKeymapValue

---@class LensLogsKeymaps
---@field include? LensKeymapValue
---@field exclude? LensKeymapValue
---@field filters? LensKeymapValue
---@field toggle_column? LensKeymapValue
---@field toggle_fields? LensKeymapValue
---@field move_column_left? LensKeymapValue
---@field move_column_right? LensKeymapValue
---@field time_range? LensKeymapValue
---@field source? LensKeymapValue
---@field target? LensKeymapValue
---@field sort? LensKeymapValue
---@field follow? LensKeymapValue
---@field trace? LensKeymapValue
---@field surrounding? LensKeymapValue
---@field history? LensKeymapValue

---@class LensKeymapsConfig
---@field ui? LensUIKeymaps
---@field logs? LensLogsKeymaps

---@alias LensKeymapActionId
---| "ui.help"
---| "ui.close"
---| "ui.select"
---| "ui.next_view"
---| "ui.previous_view"
---| "ui.next_page"
---| "ui.previous_page"
---| "ui.first_page"
---| "ui.refresh_view"
---| "ui.search"
---| "ui.copy"
---| "ui.copy_record"
---| "logs.include"
---| "logs.exclude"
---| "logs.filters"
---| "logs.toggle_column"
---| "logs.toggle_fields"
---| "logs.move_column_left"
---| "logs.move_column_right"
---| "logs.time_range"
---| "logs.source"
---| "logs.target"
---| "logs.sort"
---| "logs.follow"
---| "logs.trace"
---| "logs.surrounding"
---| "logs.history"

local M = {}

---@param value LensKeymapValue|nil
---@return string[]|nil
local function normalize(value)
	if not value or value == "" then
		return nil
	end
	local keys = type(value) == "table" and value or { value }
	return #keys > 0 and keys or nil
end

---@param action_id LensKeymapActionId
---@return string[]|nil
function M.resolve(action_id)
	local group, name = action_id:match("^(.-)%.(.*)$")
	return normalize(config.options.keymaps[group][name])
end

---@param action_id LensKeymapActionId
---@return string
function M.hint(action_id)
	local keys = M.resolve(action_id)
	return keys and (" (" .. keys[1] .. ")") or ""
end

---@return string[]
function M.validate()
	local seen = {}
	for group, maps in pairs(config.options.keymaps) do
		for name, value in pairs(maps) do
			for _, key in ipairs(normalize(value) or {}) do
				seen[key] = seen[key] or {}
				table.insert(seen[key], group .. "." .. name)
			end
		end
	end
	local problems = {}
	for key, names in pairs(seen) do
		if #names > 1 then
			table.sort(names)
			problems[#problems + 1] = string.format("keymaps: %s is bound to %s", key, table.concat(names, " and "))
		end
	end
	table.sort(problems)
	return problems
end

return M
