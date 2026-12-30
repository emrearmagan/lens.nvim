local M = {}

local BUILTIN = {
	elasticsearch = "lens.providers.elasticsearch",
	opensearch = "lens.providers.elasticsearch",
	kibana = "lens.providers.elasticsearch",
	victorialogs = "lens.providers.victorialogs",
	loki = "lens.providers.loki",
	docker = "lens.providers.docker",
	file = "lens.providers.file",
	command = "lens.providers.command",
}

---@type table<string, LensProvider>
local registry = {}

---@param name string
---@param provider LensProvider
function M.register(name, provider)
	registry[name] = provider
end

---@param name string
---@return LensProvider|nil
function M.get(name)
	if not registry[name] and BUILTIN[name] then
		M.register(name, require(BUILTIN[name]))
	end
	return registry[name]
end

return M
