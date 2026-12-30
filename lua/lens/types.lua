---@alias LensFields table<string, any> Flat, with dotted keys like "service.name"

---@class LensRecord
---@field id string|nil The backend's id, if it has one
---@field time integer|nil Unix time in ms, if the log has one
---@field fields LensFields The log's fields
---@field raw any The original line or document

---@class LensFilter
---@field field string
---@field value? any nil just checks that the field exists
---@field negate? boolean

---@class LensRange
---@field from integer|nil Unix time in ms, nil for no start
---@field to integer|nil Unix time in ms, nil for now
---@field label string

---@class LensRequest
---@field query string
---@field language string
---@field filters LensFilter[]
---@field range LensRange
---@field sort "desc"|"asc"
---@field size integer
---@field cursor any nil on the first page
---@field target string|nil Index, container or file picked with `gi`

---@class LensResult
---@field records LensRecord[]
---@field total? integer
---@field next? any Cursor of the next page, nil on the last one
---@field warning? string
