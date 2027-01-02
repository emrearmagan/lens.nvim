-- HTTP through curl.
--
-- Usage:
--   http.request(opts, on_done)   send a request, get { status, headers, body }
--   http.json(body)               decode a response body
--   http.error(res)               "HTTP 502: ..." for an error response
--   http.query_string(params)     encode params as "a=1&b=2"
--
-- Example:
--   http.request({
--     method = "POST",
--     url = "http://localhost:9428/select/logsql/query",
--     form = { query = "error" },
--   }, function(err, res)
--     print(res.status, res.body)
--   end)

local logger = require("lens.core.logger")
local process = require("lens.core.process")

local M = {}

local MARKER = "\n__lens_status__:"

---@param s any
---@return string
local function encode(s)
	return (tostring(s):gsub("[^%w%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

---@param s string
---@return string
local function config_value(s)
	return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t") .. '"'
end

---@param opts table
---@return string
local function curl_config(opts)
	local url = opts.url
	if opts.query and next(opts.query) then
		url = url .. (url:find("?", 1, true) and "&" or "?") .. M.query_string(opts.query)
	end
	local headers = vim.deepcopy(opts.headers or {})
	local body
	if opts.json ~= nil then
		body = vim.json.encode(opts.json)
		headers["Content-Type"] = headers["Content-Type"] or "application/json"
	elseif opts.form then
		body = M.query_string(opts.form)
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
		"write-out = " .. config_value(MARKER .. "%{http_code}\n%{header_json}"),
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

---@param params table<string, any>
---@return string
function M.query_string(params)
	local keys = vim.tbl_keys(params)
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = encode(k) .. "=" .. encode(params[k])
	end
	return table.concat(parts, "&")
end

---Headers and body go in on stdin, so secrets stay off the process list.
---@param opts { method?: string, url: string, query?: table<string, any>, headers?: table<string, string>, json?: any, form?: table<string, any>, insecure?: boolean, timeout?: integer }
---@param on_done fun(err: string|nil, res: { status: integer, headers: table<string, string[]>, body: string }|nil) Header names are lowercase
---@return fun() cancel
function M.request(opts, on_done)
	local started = vim.uv.hrtime()
	return process.run({ "curl", "--config", "-" }, { stdin = curl_config(opts) }, function(err, stdout)
		local context = { method = opts.method, url = opts.url, ms = math.floor((vim.uv.hrtime() - started) / 1e6) }
		if err then
			context.error = err
			logger.error("HTTP request failed", context)
			return on_done(err)
		end
		local at = stdout:find(MARKER, 1, true)
		local status, headers = stdout:sub(at + #MARKER):match("^(%d+)\n?(.*)$")
		local res = { status = tonumber(status), headers = M.json(headers) or {}, body = stdout:sub(1, at - 1) }
		context.status = res.status
		if res.status >= 400 then
			context.body = res.body:sub(1, 500)
			logger.error("HTTP request failed", context)
		else
			logger.info("HTTP request", context)
		end
		on_done(nil, res)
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

---@param res { status: integer, body: string }
---@return string
function M.error(res)
	local text = res.body:gsub("<[^>]*>", " "):gsub("%s+", " ")
	return string.format("HTTP %d: %s", res.status, vim.trim(text):sub(1, 400))
end

return M
