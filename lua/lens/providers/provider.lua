-- Provides logs to Lens. Register it, then add sources under its name.
--
-- Example:
--   require("lens").register_provider("mylogs", {
--     languages = { require("lens.core.languages").kql },
--     search = function(source, req, on_done)
--       -- Ask source.url for req.query in req.range, req.size records from req.cursor.
--       local records = { { time = 1767000000000, fields = { level = "error", message = "boom" } } }
--       on_done(nil, {
--         -- The source's transform steps. They can drop logs, so work out `next` before.
--         records = require("lens.transformers").run(records, source.transform, source),
--         next = nil, -- cursor of the next page, nil on the last one
--       })
--     end,
--     -- fields = function(source, req, on_done) end, -- field names your backend knows, for completion
--     -- targets = function(source, req, on_done) end, -- indices, containers or files to pick, the pick arrives as req.target, req is nil before the first search
--     -- follow = function(source, req, on_records, on_exit) end, -- new logs that match req, returns stop
--     -- histogram = function(source, req, step, on_done) end, -- how many logs match req, per step ms
--   })
--
--   require("lens").setup({
--     sources = {
--       mylogs = {
--         main = { url = "https://logs.example.com" },
--       },
--     },
--   })

---@class LensSource
---@field name string
---@field type string
---@field range? string Default: the `range` option
---@field views? LensViewConfig[]
---@field transform? LensTransformStep[]

---@class LensHttpSource : LensSource
---@field url string
---@field auth? LensAuth
---@field headers? table<string, LensSecret>
---@field insecure? boolean Skip TLS checks
---@field timeout? integer Seconds, default 60

---@alias LensAuth LensTokenAuth|LensBasicAuth|LensOAuth

---@class LensTokenAuth
---@field type "api_key"|"bearer"|"cookie" How `token` is sent
---@field token LensSecret

---@class LensBasicAuth
---@field type "basic"
---@field username LensSecret
---@field password LensSecret

---@class LensLocalSource : LensSource
---@field max_lines? integer Newest lines to read. Default 5000

---@class LensTransport
---@field type "mcp"

---@class LensProvider
---@field languages LensLanguage[] The first is the default
---@field transport? "mcp" Another way to reach the source, besides its own API
---@field search fun(source: LensSource, req: LensRequest, on_done: fun(err: string|nil, result: LensResult|nil)): fun()|nil
---@field fields? fun(source: LensSource, req: LensRequest, on_done: fun(err: string|nil, fields: { name: string, type?: string }[]|nil)): fun()|nil Without it, only fields of the logs on screen are known
---@field targets? fun(source: LensSource, req: LensRequest|nil, on_done: fun(err: string|nil, targets: { name: string, description?: string }[]|nil)) Indices, containers or files to pick from
---@field follow? fun(source: LensSource, req: LensRequest, on_records: fun(records: LensRecord[]), on_exit: fun(code: integer, err: string|nil)): fun()|nil Streams new logs that match `req`
---@field histogram? fun(source: LensSource, req: LensRequest, step: integer, on_done: fun(err: string|nil, buckets: LensBucket[]|nil)): fun()|nil How many logs match `req`, per `step` ms
