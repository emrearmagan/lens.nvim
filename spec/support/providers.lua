---@diagnostic disable: duplicate-set-field
local assert = require("luassert")
local client = require("lens.providers.client")
local providers = require("lens.providers")

local M = {}

local real_fetch = client.fetch
local sent = {}

---Calls `fn(..., on_done)` and waits for `on_done`.
function M.call(fn, ...)
	local done, err, res
	local args = { ... }
	args[#args + 1] = function(e, r)
		err, res, done = e, r, true
	end
	fn(unpack(args))
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

function M.req(extra)
	return vim.tbl_extend("force", { query = "", filters = {}, range = {}, sort = "desc", size = 10 }, extra or {})
end

function M.search(name, source, extra)
	return M.call(providers.get(name).search, source, M.req(extra))
end

---Answers HTTP requests with `handler(req) -> status, body` instead of the network.
---@param handler fun(req: table): integer, table|string
function M.serve(handler)
	sent = {}
	client.fetch = function(source, path, opts, on_done)
		local r = vim.tbl_extend("force", opts, { url = source.url:gsub("/+$", "") .. path })
		sent[#sent + 1] = r
		local status, body = handler(r)
		local text = type(body) == "table" and vim.json.encode(body) or body --[[@as string]]
		vim.schedule(function()
			on_done(nil, { status = status, body = text })
		end)
		return function() end
	end
end

function M.last()
	return sent[#sent]
end

function M.restore()
	client.fetch = real_fetch
end

return M
