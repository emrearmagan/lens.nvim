-- Transform steps: the built-in ones and the ones you register.
--
-- Usage:
--   transformers.run(records, steps, source)   runs the steps on each record in order, fields they add go in rec.derived
--   transformers.register(name, fn)            adds a step that `transform` can name
--   transformers.get(name)                     a registered or built-in step
--
-- Steps get one record and return it, or nil to drop it:
--   function(rec, source) ... end      your own function
--   { "extract", field = "msg" }       a registered step with its options
--
-- Example:
--   transformers.run(records, {
--     { "extract", field = "message" },
--     function(rec)
--       return rec.fields.level ~= "debug" and rec or nil
--     end,
--   })

local M = {}

---A registered step: gets one log, its options and the source, returns the log or nil to drop it.
---@alias LensTransformer fun(rec: LensRecord, opts: table, source?: LensSource): LensRecord|nil
---Your own function, the same without options.
---@alias LensTransformFn fun(rec: LensRecord, source?: LensSource): LensRecord|nil
---A built-in or registered step by name, then its options, like { "extract", field = "log" }.
---@alias LensNamedStep { [1]: string, [string]: any }
---@alias LensTransformStep LensTransformFn|LensNamedStep

---@type table<string, LensTransformer>
local registry = {
	extract = require("lens.transformers.extract"),
	pattern = require("lens.transformers.pattern"),
	rename = require("lens.transformers.rename"),
}

---@param rec LensRecord
---@param steps LensTransformStep[]
---@param source? LensSource
---@return LensRecord|nil
local function transform(rec, steps, source)
	local had = {}
	for key in pairs(rec.fields) do
		had[key] = true
	end

	for _, step in ipairs(steps) do
		if type(step) == "function" then
			rec = step(rec, source)
		else
			rec = registry[step[1]](rec, step, source)
		end

		if not rec then
			return nil
		end
	end

	for key in pairs(rec.fields) do
		if not had[key] then
			rec.derived = rec.derived or {}
			rec.derived[key] = true
		end
	end
	return rec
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
	if not steps or #steps == 0 then
		return records
	end

	local out = {}
	for _, rec in ipairs(records) do
		local kept = transform(rec, steps, source)
		if kept then
			out[#out + 1] = kept
		end
	end

	return out
end

return M
