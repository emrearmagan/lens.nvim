-- HTTP through curl.
--
-- Usage:
--   http.fetch(source, path, opts, on_done)   to a source's url, with its auth, TLS and timeout
--   http.json(body)                           decode a response body
--   http.error(res)                           "HTTP 502: ..." for an error response

local process = require("lens.core.process")

local M = {}

local MARKER = "\n__lens_status__:"

local TOKEN_HEADERS = {
	api_key = { "Authorization", "ApiKey " },
	bearer = { "Authorization", "Bearer " },
	cookie = { "Cookie", "" },
}

local secrets = {}

---@param s any
---@return string
local function encode(s)
	return (tostring(s):gsub("[^%w%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

---@param params table<string, any>
---@return string
local function query_string(params)
	local keys = vim.tbl_keys(params)
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = encode(k) .. "=" .. encode(params[k])
	end
	return table.concat(parts, "&")
end

---@param s string
---@return string
local function config_value(s)
	return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t") .. '"'
end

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

---@param opts table
---@return string
local function curl_config(opts)
	local url = opts.url
	if opts.query and next(opts.query) then
		url = url .. (url:find("?", 1, true) and "&" or "?") .. query_string(opts.query)
	end
	local headers = vim.deepcopy(opts.headers or {})
	local body
	if opts.json ~= nil then
		body = vim.json.encode(opts.json)
		headers["Content-Type"] = headers["Content-Type"] or "application/json"
	elseif opts.form then
		body = query_string(opts.form)
		headers["Content-Type"] = headers["Content-Type"] or "application/x-www-form-urlencoded"
	end
	local lines = {
		"url = " .. config_value(url),
		"request = " .. config_value(opts.method or (body and "POST" or "GET")),
		"silent",
		"show-error",
		"compressed",
		"connect-timeout = 10",
		"max-time = " .. tostring(opts.timeout or 60),
		"write-out = " .. config_value(MARKER .. "%{http_code}"),
	}
	if opts.insecure then
		lines[#lines + 1] = "insecure"
	end
	local names = vim.tbl_keys(headers)
	table.sort(names)
	for _, name in ipairs(names) do
		lines[#lines + 1] = "header = " .. config_value(name .. ": " .. tostring(headers[name]))
	end
	if body then
		lines[#lines + 1] = "data-binary = " .. config_value(body)
	end
	return table.concat(lines, "\n") .. "\n"
end

---Headers and body go in on stdin, so secrets stay off the process list.
---@param opts { method?: string, url: string, query?: table<string, any>, headers?: table<string, string>, json?: any, form?: table<string, any>, insecure?: boolean, timeout?: integer }
---@param on_done fun(err: string|nil, res: { status: integer, body: string }|nil)
---@return fun() cancel
local function request(opts, on_done)
	return process.run({ "curl", "--config", "-" }, { stdin = curl_config(opts) }, function(err, stdout)
		if err then
			return on_done(err)
		end
		local at = stdout:find(MARKER, 1, true)
		on_done(nil, { status = tonumber(stdout:sub(at + #MARKER)), body = stdout:sub(1, at - 1) })
	end)
end

---@param body string
---@return table<string, any>|nil data
---@return string|nil err
function M.json(body)
	local ok, data = pcall(vim.json.decode, body, { luanil = { object = true } })
	if not ok or type(data) ~= "table" then
		return nil, "Invalid JSON response: " .. vim.trim(body):sub(1, 200)
	end
	return data
end

---"HTTP 502: Bad Gateway": the start of the body as one line of text, without HTML tags.
---@param res { status: integer, body: string }
---@return string
function M.error(res)
	local text = res.body:gsub("<[^>]*>", " "):gsub("%s+", " ")
	return string.format("HTTP %d: %s", res.status, vim.trim(text):sub(1, 400))
end

---@param source LensHttpSource
---@param path string
---@param opts { method?: string, query?: table<string, any>, headers?: table<string, string>, json?: any, form?: table<string, any> } Its headers win over the source headers
---@param on_done fun(err: string|nil, res: { status: integer, body: string }|nil)
---@return fun() cancel
function M.fetch(source, path, opts, on_done)
	local headers, err = auth_headers(source)
	if not source.url then
		headers, err = nil, "the source needs `url`"
	end
	if not headers then
		vim.schedule(function()
			on_done(err)
		end)
		return function() end
	end
	return request(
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

return M
