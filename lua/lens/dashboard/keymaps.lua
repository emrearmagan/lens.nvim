local controller = require("lens.dashboard.controller")
local help = require("lens.ui.help")
local util = require("lens.core.util")

local M = {}

---@type LensHelpItem[]
local KEYS = {
	{ "ui.select", "Show the log or zoom into the bars", controller.select, { "n", "x" } },
	{ "ui.copy_record", "Copy the log", controller.copy_log },
	{ "logs.toggle_fields", "Show fields", controller.toggle_fields },
	{ "ui.search", "Edit the query", controller.edit_query },
	{ "logs.history", "Recent searches", controller.pick_history },
	{ "logs.time_range", "Time range", controller.pick_range },
	{ "logs.filters", "Remove filters", controller.pick_filter },
	{ "ui.next_page", "Next page", controller.next_page },
	{ "ui.previous_page", "Previous page", controller.previous_page },
	{ "ui.first_page", "First page", controller.first_page },
	{ "ui.refresh_view", "Run the search again", controller.run },
	{ "logs.follow", "Follow new logs", controller.toggle_follow },
	{ "logs.sort", "Oldest or newest first", controller.toggle_sort },
	{ "logs.trace", "Logs of the same request", controller.trace },
	{ "logs.surrounding", "Logs around this one", controller.surrounding },
	{ "logs.source", "Switch source", controller.pick_source },
	{ "logs.target", "Pick an index, container or file", controller.pick_target },
	{ "ui.next_view", "Next view", util.partial(controller.cycle_view, 1) },
	{ "ui.previous_view", "Previous view", util.partial(controller.cycle_view, -1) },
	{ "ui.help", "Show keys", help.show },
	{
		"ui.close",
		"Close",
		function()
			require("lens.dashboard").close()
		end,
	},
}

---@param buf integer
---@param source LensSource
function M.bind(buf, source)
	local views = {}
	for _, view in ipairs(source.views) do
		if view.key then
			views[#views + 1] = { { view.key }, "Go to " .. view.name, util.partial(controller.switch_view, view) }
		end
	end

	help.register(buf, "View", KEYS)
	help.register(buf, "Views", views, { hidden = true })
end

return M
