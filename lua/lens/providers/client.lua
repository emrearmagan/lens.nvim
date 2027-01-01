-- Requests to a source's url, with its auth, TLS and timeout.
--
-- Usage:
--   client.fetch(source, path, opts, on_done)
--
-- Example:
--   client.fetch(source, "/select/logsql/query", { method = "POST", form = { query = "error" } }, function(err, res)
--     print(res.status, res.body)
--   end)

local http = require("lens.core.http")
local oauth = require("lens.core.oauth")

---A string, or a function that returns one. The function runs once, and again after a 401 or 403.
---@alias LensSecret string|fun(): string

local M = {}

local TOKEN_HEADERS = {
	api_key = { "Authorization", "ApiKey " },
	bearer = { "Authorization", "Bearer " },
	cookie = { "Cookie", "" },
}

local secrets = {}

---@param value LensSecret|nil
---@return string|nil value
---@return string|nil err
local function resolve(value)
	if type(value) ~= "function" then
		return value
	end
	if not secrets[value] then
		local ok, result = pcall(value)
		if not ok then
			return nil, tostring(result)
		end
		secrets[value] = result
	end
	return secrets[value]
end

---@param source LensHttpSource
---@return table<string, string>|nil headers
---@return string|nil err
local function auth_headers(source)
	local headers = {}
	local method = source.auth_method
	if method == "basic" then
		local basic = source.basic or {}
		local user, uerr = resolve(basic.username)
		local pass, perr = resolve(basic.password)
		if not (user and pass) then
			return nil, uerr or perr or "auth_method basic needs `basic = { username, password }`"
		end
		headers.Authorization = "Basic " .. vim.base64.encode(user .. ":" .. pass)
	elseif method then
		local header = TOKEN_HEADERS[method]
		if not header then
			return nil, "unknown auth_method: " .. method
		end
		local token, err = resolve(source.token)
		if not token then
			return nil, err or ("auth_method " .. method .. " needs `token`")
		end
		headers[header[1]] = header[2] .. token
	end
	for name, value in pairs(source.headers or {}) do
		local v, err = resolve(value)
		if err then
			return nil, err
		end
		headers[name] = v
	end
	return headers
end

---@param source LensHttpSource
---@param path string
---@param opts { method?: string, query?: table<string, any>, headers?: table<string, string>, json?: any, form?: table<string, any> }
---@param on_done fun(err: string|nil, res: { status: integer, headers: table<string, string[]>, body: string }|nil)
---@return fun() cancel
local function send(source, path, opts, on_done)
	local headers, err = nil, "the source needs `url`"
	if source.url then
		headers, err = auth_headers(source)
	end
	if not headers then
		vim.schedule(function()
			on_done(err)
		end)
		return function() end
	end
	return http.request(
		vim.tbl_extend("force", opts, {
			url = source.url:gsub("/+$", "") .. path,
			headers = vim.tbl_extend("force", headers, opts.headers or {}),
			insecure = source.insecure,
			timeout = source.timeout,
		}),
		function(herr, res)
			if res and (res.status == 401 or res.status == 403) then
				secrets = {}
			end
			on_done(herr, res)
		end
	)
end

---@param source LensHttpSource
---@param path string
---@param opts { method?: string, query?: table<string, any>, headers?: table<string, string>, json?: any, form?: table<string, any> } Its headers win over the source headers
---@param on_done fun(err: string|nil, res: { status: integer, headers: table<string, string[]>, body: string }|nil)
---@return fun() cancel
function M.fetch(source, path, opts, on_done)
	if source.auth_method ~= "oauth" then
		return send(source, path, opts, on_done)
	end

	local cancel, cancelled = function() end, false
	oauth.token(source, function(err, token)
		if cancelled then
			return
		elseif not token then
			return on_done(err)
		end

		local bearer = vim.tbl_extend("force", source, { auth_method = "bearer", token = token })
		cancel = send(bearer, path, opts, function(serr, res)
			if res and res.status == 401 then
				oauth.expire(source)
			end
			on_done(serr, res)
		end)
	end)
	return function()
		cancelled = true
		cancel()
	end
end

return M
