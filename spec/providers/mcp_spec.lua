---@diagnostic disable: duplicate-set-field, need-check-nil
local http = require("lens.core.http")
local mcp = require("lens.providers.mcp")

local real_request = http.request
local sent

after_each(function()
	http.request = real_request
end)

---Answers each request with `handler(msg, headers) -> status, body, headers`.
local function serve(handler)
	sent = {}
	http.request = function(opts, on_done)
		sent[#sent + 1] = opts
		local status, body, headers = handler(opts.json, opts.headers)
		local text = type(body) == "table" and vim.json.encode(body) or body or ""
		vim.schedule(function()
			on_done(nil, { status = status, headers = headers or {}, body = text })
		end)
		return function() end
	end
end

local function call(source, name, args)
	local done, err, res
	mcp.call(source, name, args, function(e, r)
		done, err, res = true, e, r
	end)
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

local function methods()
	return vim.tbl_map(function(r)
		return r.json.method
	end, sent)
end

local SEARCH = {
	name = "search",
	inputSchema = {
		type = "object",
		properties = {
			index = { type = "string", ["x-mcp-header"] = "Index" },
			queryBody = { type = "object" },
		},
	},
}

describe("mcp", function()
	it("calls tools without a session", function()
		serve(function(msg)
			local result = msg.method == "tools/list" and { tools = { SEARCH } } or { content = {} }
			return 200, { jsonrpc = "2.0", id = msg.id, result = result }
		end)
		local source = { name = "stateless", type = "elasticsearch", url = "https://logs.test/mcp" }
		local err = call(source, "search", function(schema)
			assert.are.equal("object", schema.properties.queryBody.type)
			return { index = "logs-*", queryBody = { size = 1 } }
		end)
		assert.is_nil(err)

		local list, run = sent[1], sent[2]
		assert.are.equal("https://logs.test/mcp", list.url)
		assert.are.equal("2026-07-28", list.headers["MCP-Protocol-Version"])
		assert.are.equal("tools/list", list.headers["Mcp-Method"])
		assert.are.equal("2026-07-28", list.json.params._meta["io.modelcontextprotocol/protocolVersion"])
		assert.are.equal("search", run.headers["Mcp-Name"])
		assert.are.equal("logs-*", run.headers["Mcp-Param-Index"])
		assert.are.same({ index = "logs-*", queryBody = { size = 1 } }, run.json.params.arguments)

		call(source, "search", { index = "läufe" })
		assert.are.same({ "tools/list", "tools/call", "tools/call" }, methods())
		assert.are.equal("=?base64?" .. vim.base64.encode("läufe") .. "?=", sent[3].headers["Mcp-Param-Index"])
	end)

	it("opens a session on older servers and a new one when it runs out", function()
		local live, count = nil, 0
		serve(function(msg, headers)
			local function stream(result)
				local event = vim.json.encode({ jsonrpc = "2.0", id = msg.id, result = result })
				return 200, "event: message\ndata: " .. event .. "\n\n"
			end
			if msg.method == "initialize" then
				count = count + 1
				live = "s" .. count
				local status, body = stream({ protocolVersion = "2025-06-18", capabilities = {} })
				return status, body, { ["mcp-session-id"] = { live } }
			elseif msg.method == "notifications/initialized" then
				return 202, ""
			elseif not live or headers["Mcp-Session-Id"] ~= live then
				return headers["Mcp-Session-Id"] and 404 or 400, "Bad Request: No valid session ID provided"
			end
			return stream(msg.method == "tools/list" and { tools = { SEARCH } } or { content = {} })
		end)
		local source = { name = "sessions", type = "elasticsearch", url = "https://logs.test/mcp" }
		assert.is_nil((call(source, "search", { index = "a" })))
		assert.are.equal("2025-11-25", sent[2].json.params.protocolVersion)
		assert.are.equal("2025-06-18", sent[4].headers["MCP-Protocol-Version"])
		assert.are.equal("s1", sent[4].headers["Mcp-Session-Id"])
		assert.is_nil(sent[4].json.params)

		live = nil
		assert.is_nil((call(source, "search", { index = "a" })))
		assert.are.same({
			"tools/list",
			"initialize",
			"notifications/initialized",
			"tools/list",
			"tools/call",
			"tools/call",
			"initialize",
			"notifications/initialized",
			"tools/call",
		}, methods())
		assert.are.equal("s2", sent[#sent].headers["Mcp-Session-Id"])
	end)

	it("reports tool errors and missing tools", function()
		serve(function(msg)
			local result = msg.method == "tools/list" and { tools = { SEARCH } }
				or { isError = true, content = { { type = "text", text = "no such index" } } }
			return 200, { jsonrpc = "2.0", id = msg.id, result = result }
		end)
		local source = { name = "errors", type = "elasticsearch", url = "https://logs.test/mcp" }
		assert.are.equal("MCP tool error: no such index", (call(source, "search", { index = "x" })))
		assert.matches("has no count tool", (call(source, "count", {})))
	end)
end)
