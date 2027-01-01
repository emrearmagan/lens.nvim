local M = {}

---Sources by type, then by name: `victorialogs = { home = { url = ... } }`.
---@class LensSources
---@field elasticsearch? table<string, LensElasticsearchSource>
---@field opensearch? table<string, LensElasticsearchSource>
---@field kibana? table<string, LensElasticsearchSource>
---@field victorialogs? table<string, LensVictoriaLogsSource>
---@field loki? table<string, LensLokiSource>
---@field docker? table<string, LensDockerSource>
---@field file? table<string, LensFileSource>
---@field command? table<string, LensCommandSource>
---@field [string] table<string, table> Sources of your own providers

---Example:
---  views = {
---    {
---      name = "Errors",
---      key = "1",
---      query = "level: error",
---      language = "kql",
---      filters = { { field = "service", value = "checkout" } },
---      columns = { "time", "service", "message" },
---      widths = { service = 20 },
---      range = "1h",
---      sort = "desc",
---      target = "logs-*",
---    },
---  }
---@class LensViewConfig
---@field name? string
---@field key? string
---@field query? string
---@field language? string
---@field filters? LensFilter[]
---@field columns? string[] Field names, plus "time" for the record's timestamp and "document" for all its fields
---@field widths? table<string, integer> Max width per column
---@field range? string
---@field sort? "desc"|"asc"
---@field target? string Index, container or file

---@class LensConfig
M.defaults = {
	---@type LensSources
	sources = {},
	range = "15m",
	page_size = 100,
	-- First match wins.
	correlation_fields = {
		"trace.id",
		"trace_id",
		"traceId",
		"transaction.id",
		"request.id",
		"request_id",
		"requestId",
		"correlation_id",
		"correlationId",
	},
	ui = {
		-- strftime format of the time column, %L is milliseconds.
		time_format = "%Y-%m-%d %H:%M:%S.%L",
		---@type LensHighlightRule[]
		highlights = {},
		fields = { open = false, width = 0.2 },
		inspector = { open = false, width = 0.4 },
		histogram = true,
	},
	---@type LensKeymapsConfig
	keymaps = {
		ui = {
			help = "g?",
			close = "q",
			select = { "<CR>", "o" },
			next_view = "<Tab>",
			previous_view = "<S-Tab>",
			next_page = "]p",
			previous_page = "[p",
			first_page = "[P",
			refresh_view = "R",
			search = "i",
			copy = "y",
			copy_record = "Y",
		},
		logs = {
			include = "+",
			exclude = "!",
			filters = "X",
			toggle_column = "<Space>",
			toggle_fields = "f",
			move_column_left = "K",
			move_column_right = "J",
			time_range = "t",
			source = "s",
			target = "gi",
			sort = "S",
			follow = "F",
			trace = "T",
			surrounding = "C",
			history = "gh",
		},
	},
}

M.options = vim.deepcopy(M.defaults)

---@type LensSource[]
M.sources = {}

---Unnamed sources and types without a provider are left out, `:checkhealth lens` reports them.
---@param sources LensSources
---@return LensSource[]
local function flatten(sources)
	local providers = require("lens.providers")
	local list = {}
	for kind, group in pairs(sources) do
		if providers.get(kind) then
			for name, s in pairs(group) do
				if type(name) == "string" then
					local source = vim.deepcopy(s)
					source.name, source.type = name, kind
					source.views = source.views or {}
					list[#list + 1] = source
				end
			end
		end
	end
	table.sort(list, function(a, b)
		return a.name < b.name
	end)
	return list
end

---@param opts? LensConfig
function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	M.sources = flatten(M.options.sources)
	if #M.sources == 0 then
		M.sources = { require("lens.demo").source() }
	end
end

---@param name string|nil
---@return LensSource|nil
function M.source(name)
	for _, s in ipairs(M.sources) do
		if s.name == name then
			return s
		end
	end
	if name == "demo" then
		return require("lens.demo").source()
	end
end

return M
