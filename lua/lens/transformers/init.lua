-- Transform steps: the built-in ones and the ones you register.
--
-- Usage:
--   transformers.run(records, steps, source)   each step gets all records and returns the ones to keep,
--                                              then records without a time get one from { "time" }
--   transformers.register(name, fn)            adds a step that `transform` can name
--   transformers.get(name)                     a registered or built-in step
--
-- Steps:
--   function(fields, source) ... end   one log at a time, return nil to drop it
--   { "extract", field = "msg" }       a registered step with its options
--
-- Every step also gets the source the records came from.
--
-- Example:
--   transformers.run(records, {
--     { "extract" },
--     function(fields)
--       return fields.level ~= "debug" and fields or nil
--     end,
--   })

local M = {}

---A registered step: gets all logs and its options, returns the logs to keep.
---@alias LensTransformer fun(records: LensRecord[], opts: table, source?: LensSource): LensRecord[]
---Your own function, one log at a time.
---@alias LensTransformFn fun(fields: LensFields, source?: LensSource): LensFields|nil
---A built-in or registered step by name, then its options, like { "extract", field = "log" }.
---@alias LensNamedStep { [1]: string, [string]: any }
---@alias LensTransformStep LensTransformFn|LensNamedStep

-- Steps by name, the built-in ones first.
---@type table<string, LensTransformer>
local registry = {
	extract = require("lens.transformers.extract"),
	time = require("lens.transformers.time"),
}

---Calls `fn` with the fields of each record. nil drops the record.
---@param records LensRecord[]
---@param fn LensTransformFn
---@param source? LensSource
---@return LensRecord[]
local function each(records, fn, source)
	local out = {}
	for _, rec in ipairs(records) do
		rec.fields = fn(rec.fields, source)
		if rec.fields then
			out[#out + 1] = rec
		end
	end

	return out
end

---@param name string
---@param fn LensTransformer
function M.register(name, fn)
	registry[name] = fn
end

---@param name string
---@return LensTransformer|nil
function M.get(name)
	return registry[name]
end

---@param records LensRecord[]
---@param steps? LensTransformStep[]
---@param source? LensSource
---@return LensRecord[]
function M.run(records, steps, source)
	for _, step in ipairs(steps or {}) do
		if type(step) == "function" then
			records = each(records, step, source)
		else
			records = M.get(step[1])(records, step, source)
		end
	end

	return M.get("time")(records, {})
end

return M
