local M = {}

---@param opts? LensConfig
function M.setup(opts)
	require("lens.config").setup(opts)
	require("lens.commands").setup()
end

---@param source? string
function M.open(source)
	require("lens.dashboard").open(source)
end

function M.close()
	require("lens.dashboard").close()
end

---@param name string
---@param provider LensProvider
function M.register_provider(name, provider)
	require("lens.providers").register(name, provider)
end

---@param name string
---@param fn LensTransformer
function M.register_transformer(name, fn)
	require("lens.transformers").register(name, fn)
end

return M
