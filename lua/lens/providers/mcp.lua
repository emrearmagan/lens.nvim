-- Calls tools of an MCP server, for sources with `transport = { type = "mcp" }`. Talks to the source's
-- url over streamable HTTP, without a session first and with one for servers older than 2026-07-28.
--
-- Usage:
--   mcp.call(source, tool, args, on_done)   args can be a function that gets the tool's input schema
--   mcp.text(result)                        the text content of a tool result

local client = require("lens.providers.client")
local http = require("lens.core.http")
local logger = require("lens.core.logger")

---@alias LensMcpFetch fun(opts: table, on_done: fun(err: string|nil, res: { status: integer, headers: table<string, string[]>, body: string }|nil))

---@class LensMcpServer
---@field version? string
---@field session? string
---@field tools table<string, table>

local M = {}

local VERSION = "2026-07-28"
local OLD_VERSION = "2025-11-25"
local CLIENT = { name = "lens.nvim", version = require("lens.version") }

---@type table<string, LensMcpServer>
local servers = {}

local last_id = 0

---Headers take plain ASCII, anything else goes in base64.
---@param value any
---@return string
local function header_value(value)
	local s = tostring(value)
	if s:find("[^ -~]") or s:find("^%s") or s:find("%s$") or s:find("^=%?base64%?.*%?=$") then
		return "=?base64?" .. vim.base64.encode(s) .. "?="
	end
	return s
end

---Arguments the tool wants in headers too. Only top-level ones.
---@param tool table
---@param args table<string, any>
---@return table<string, string>|nil headers
---@return string|nil err
local function param_headers(tool, args)
	local headers, seen = {}, {}
	for key, prop in pairs((tool.inputSchema or {}).properties or {}) do
		local name = type(prop) == "table" and prop["x-mcp-header"]
		if name then
			local valid = type(name) == "string"
				and name:match("^[%w!#$%%&'*+%-.^_`|~]+$")
				and not seen[name:lower()]
				and vim.tbl_contains({ "string", "integer", "boolean" }, prop.type)
			if not valid then
				return nil, "the MCP tool " .. tool.name .. " has an invalid x-mcp-header"
			end
			seen[name:lower()] = true
			if args[key] ~= nil then
				headers["Mcp-Param-" .. name] = header_value(args[key])
			end
		end
	end
	return headers
end

---The answer to request `id`, sent as JSON or as an event stream.
---@param body string
---@param id integer
---@return table|nil
local function answer(body, id)
	local msg = http.json(body)
	if msg then
		return msg
	end
	body = body:gsub("\r\n?", "\n")
	for event in (body .. "\n\n"):gmatch("(.-)\n\n") do
		local data = {}
		for value in ("\n" .. event):gmatch("\ndata: ?([^\n]*)") do
			data[#data + 1] = value
		end
		msg = http.json(table.concat(data, "\n"))
		if msg and msg.id == id then
			return msg
		end
	end
end

---@param params table|nil
---@return table
local function with_meta(params)
	return vim.tbl_extend("force", params or {}, {
		_meta = {
			["io.modelcontextprotocol/protocolVersion"] = VERSION,
			["io.modelcontextprotocol/clientInfo"] = CLIENT,
			["io.modelcontextprotocol/clientCapabilities"] = vim.empty_dict(),
		},
	})
end

---@param fetch LensMcpFetch
---@param server LensMcpServer
---@param method string
---@param params table|nil
---@param headers table<string, string>|nil
---@param on_done fun(err: string|nil, result: table|nil, res: table|nil)
local function post(fetch, server, method, params, headers, on_done)
	local id
	if not method:find("^notifications/") then
		last_id = last_id + 1
		id = last_id
	end
	headers = vim.tbl_extend("force", headers or {}, {
		Accept = "application/json, text/event-stream",
		["Mcp-Method"] = header_value(method),
		["MCP-Protocol-Version"] = server.version,
		["Mcp-Session-Id"] = server.session,
	})
	local msg = { jsonrpc = "2.0", id = id, method = method, params = params }
	fetch({ method = "POST", json = msg, headers = headers }, function(err, res)
		if not res then
			return on_done(err)
		end
		local reply = id and answer(res.body, id) or {}
		if res.status >= 400 or reply.error then
			local rpc_err = type(reply.error) == "table" and reply.error.message
			return on_done(rpc_err and ("MCP error: " .. rpc_err) or http.error(res), nil, res)
		elseif id and not reply.result then
			return on_done("the MCP server sent no answer", nil, res)
		end
		on_done(nil, reply.result, res)
	end)
end

---Starts a session, the way servers before 2026-07-28 want it.
---@param fetch LensMcpFetch
---@param source LensHttpSource
---@param on_done fun(err: string|nil, server: LensMcpServer|nil)
local function connect(fetch, source, on_done)
	local server = { tools = {} }
	local params = { protocolVersion = OLD_VERSION, capabilities = vim.empty_dict(), clientInfo = CLIENT }
	post(fetch, server, "initialize", params, nil, function(err, result, res)
		if not result then
			return on_done(err)
		end
		local session = res and res.headers["mcp-session-id"]
		server.version = result.protocolVersion
		server.session = session and session[1]
		post(fetch, server, "notifications/initialized", nil, nil, function(nerr)
			if nerr then
				return on_done(nerr)
			end
			servers[source.name] = server
			on_done(nil, server)
		end)
	end)
end

---@param fetch LensMcpFetch
---@param source LensHttpSource
---@param method string
---@param params table|nil
---@param headers table<string, string>|nil
---@param on_done fun(err: string|nil, result: table|nil)
local function rpc(fetch, source, method, params, headers, on_done)
	local server = servers[source.name]
	if server and server.version ~= VERSION then
		return post(fetch, server, method, params, headers, function(err, result, res)
			if not (res and res.status == 404 and server.session) then
				return on_done(err, result)
			end
			-- The session ran out.
			connect(fetch, source, function(cerr, fresh)
				if not fresh then
					return on_done(cerr)
				end
				post(fetch, fresh, method, params, headers, function(perr, presult)
					on_done(perr, presult)
				end)
			end)
		end)
	end

	local modern = server or { version = VERSION, tools = {} }
	post(fetch, modern, method, with_meta(params), headers, function(err, result, res)
		if not server and res and res.status == 400 then
			-- Older servers turn it down without a session.
			return connect(fetch, source, function(cerr)
				if cerr then
					return on_done(cerr)
				end
				rpc(fetch, source, method, params, headers, on_done)
			end)
		elseif result and not server then
			servers[source.name] = modern
		end
		on_done(err, result)
	end)
end

---@param fetch LensMcpFetch
---@param source LensHttpSource
---@param name string
---@param on_done fun(err: string|nil, tool: table|nil)
local function find_tool(fetch, source, name, on_done)
	local cached = servers[source.name] and servers[source.name].tools[name]
	if cached then
		return on_done(nil, cached)
	end
	local function page(cursor)
		rpc(fetch, source, "tools/list", cursor and { cursor = cursor }, nil, function(err, result)
			if not result then
				return on_done(err)
			end
			for _, tool in ipairs(result.tools or {}) do
				if tool.name == name then
					servers[source.name].tools[name] = tool
					return on_done(nil, tool)
				end
			end
			if result.nextCursor then
				return page(result.nextCursor)
			end
			on_done("the MCP server has no " .. name .. " tool")
		end)
	end
	page()
end

---@param result table
---@return string
function M.text(result)
	local parts = {}
	for _, item in ipairs(result.content or {}) do
		if item.type == "text" then
			parts[#parts + 1] = item.text
		end
	end
	return table.concat(parts, "\n")
end

---@param source LensHttpSource
---@param name string
---@param args table|fun(schema: table): table
---@param on_done fun(err: string|nil, result: table|nil)
---@return fun() cancel
function M.call(source, name, args, on_done)
	local function finish(err, result)
		if err then
			logger.error("MCP tool call failed", { source = source.name, tool = name, error = err })
		end
		on_done(err, result)
	end

	local cancel, cancelled = function() end, false
	local function fetch(opts, done)
		cancel = client.fetch(source, "", opts, function(err, res)
			if not cancelled then
				done(err, res)
			end
		end)
	end

	find_tool(fetch, source, name, function(err, tool)
		if not tool then
			return finish(err)
		end
		local values = (type(args) == "function" and args(tool.inputSchema or {}) or args) --[[@as table<string, any>]]
		local headers, herr = param_headers(tool, values)
		if not headers then
			return finish(herr)
		end
		headers["Mcp-Name"] = header_value(name)
		rpc(fetch, source, "tools/call", { name = name, arguments = values }, headers, function(cerr, result)
			if result and result.isError then
				return finish("MCP tool error: " .. M.text(result))
			end
			finish(cerr, result)
		end)
	end)
	return function()
		cancelled = true
		cancel()
	end
end

return M
