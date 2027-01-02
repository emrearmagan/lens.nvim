---@alias LensFields table<string, any> Flat, with dotted keys like "service.name"

---@class LensRecord
---@field id string|nil
---@field time integer|nil Unix time in ms
---@field fields LensFields
---@field raw any The original line or document
---@field stream? LensFilter[] The log's own stream, for the logs around it
---@field derived? table<string, true> Fields a transform step added

---@class LensFilter
---@field field string
---@field value? any nil just checks that the field exists
---@field negate? boolean

---@class LensRange
---@field from integer|nil Unix time in ms, nil for no start
---@field to integer|nil Unix time in ms, nil for now

---@class LensRequest
---@field query string
---@field language LensLanguageName
---@field filters LensFilter[]
---@field range LensRange
---@field sort "desc"|"asc"
---@field size integer
---@field cursor any nil on the first page
---@field target string|nil Index, container or file

---@class LensBucket
---@field time integer Start of the bucket, Unix time in ms
---@field count integer

---@class LensResult
---@field records LensRecord[]
---@field total? integer
---@field next? any Cursor of the next page, nil on the last one
---@field warning? string
