-- OAuth sign-in for sources with `auth_method = "oauth"`.
--
-- Usage:
--   oauth.login(source, on_done)   sign in through the browser
--   oauth.token(source, on_done)   get a valid access token, refreshed if it expired
--   oauth.expire(source)           mark the token expired, the next request refreshes it

local http = require("lens.core.http")
local storage = require("lens.core.storage")

---@class LensOAuthConfig
---@field issuer string
---@field client_id string
---@field callback_port? integer
---@field scopes? string[]

---@class LensOAuthToken
---@field access_token string
---@field refresh_token? string
---@field expires_at? integer
---@field token_url string
---@field issuer string
---@field client_id string

local M = {}

local LEEWAY = 30

---@type fun()|nil
local stop_login

---One refresh at a time, the server may replace the refresh token on each use.
---@type table<string, function[]>
local refreshing = {}

---@param source LensHttpSource
---@return string
local function path(source)
	return "oauth/" .. source.name .. ".json"
end

---@param source LensHttpSource
---@param why? string
---@return string
local function signed_out(source, why)
	why = why and (" (" .. why .. ")") or ""
	return string.format("Not signed in to %s%s, run :Lens auth %s", source.name, why, source.name)
end

---@param bytes string
---@return string
local function base64url(bytes)
	return (vim.base64.encode(bytes):gsub("%+", "-"):gsub("/", "_"):gsub("=", ""))
end

---@param s string
---@return string bytes
local function sha256(s)
	return (vim.fn.sha256(s):gsub("%x%x", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

---@param s string
---@return string
local function unescape(s)
	return (s:gsub("%+", " "):gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

---@param opts { method?: string, url: string, form?: table<string, any> }
---@param on_done fun(err: string|nil, data: table|nil)
local function request(opts, on_done)
	http.request(opts, function(err, res)
		if not res then
			return on_done(err)
		end
		local data, jerr = http.json(res.body)
		if res.status >= 400 then
			return on_done(data and (data.error_description or data.error) or http.error(res))
		end
		on_done(jerr, data)
	end)
end

---@param issuer string
---@param on_done fun(err: string|nil, meta: table|nil)
local function discover(issuer, on_done)
	local origin, rest = issuer:match("^(https://[^/?#]+)([^?#]*)$")
	if not origin then
		return on_done("oauth.issuer must be an https url without query or fragment")
	end
	rest = rest:gsub("/+$", "")
	local urls = {
		origin .. "/.well-known/oauth-authorization-server" .. rest,
		origin .. rest .. "/.well-known/openid-configuration",
	}

	local function try(i, last_err)
		if not urls[i] then
			return on_done(last_err)
		end
		request({ url = urls[i] }, function(err, meta)
			if meta and meta.issuer == issuer then
				return on_done(nil, meta)
			end
			try(i + 1, meta and ("the metadata is for issuer " .. tostring(meta.issuer)) or err)
		end)
	end
	try(1)
end

---@param source LensHttpSource
---@param data table
---@param old table
---@return LensOAuthToken|nil token
---@return string|nil err
local function save(source, data, old)
	if not data.access_token then
		return nil, "the answer has no access token"
	elseif data.token_type and data.token_type:lower() ~= "bearer" then
		return nil, "lens only supports bearer tokens, got " .. tostring(data.token_type)
	end
	local token = {
		access_token = data.access_token,
		refresh_token = data.refresh_token or old.refresh_token,
		expires_at = data.expires_in and os.time() + data.expires_in or nil,
		token_url = old.token_url,
		issuer = old.issuer,
		client_id = old.client_id,
	}
	storage.write(path(source), token)
	return token
end

---@param port integer
---@param on_query fun(query: table<string, string>)
---@return uv.uv_tcp_t|nil server
---@return string|nil err
local function listen(port, on_query)
	local server = assert(vim.uv.new_tcp())
	local ok, err = server:bind("127.0.0.1", port)
	if ok then
		ok, err = server:listen(8, function()
			local conn = assert(vim.uv.new_tcp())
			server:accept(conn)
			conn:read_start(function(_, chunk)
				conn:read_stop()
				local query = chunk and chunk:match("^GET /callback%?(%S*)")
				local status = query and "200 OK" or "404 Not Found"
				local text = query and "Done, you can close this tab." or "Not found"
				local reply = "HTTP/1.1 %s\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n%s"
				conn:write(reply:format(status, text), function()
					conn:close()
				end)
				if query then
					local params = {}
					for key, value in query:gmatch("([^&=]+)=([^&]*)") do
						params[key] = unescape(value)
					end
					vim.schedule(function()
						on_query(params)
					end)
				end
			end)
		end)
	end
	if not ok then
		server:close()
		return nil, err
	end
	return server
end

---@param source LensHttpSource
---@param on_done fun(err: string|nil)
function M.login(source, on_done)
	local opts = source.oauth or {}
	if not (opts.issuer and opts.client_id) then
		return on_done("auth_method oauth needs `oauth = { issuer = ..., client_id = ... }`")
	end
	if stop_login then
		stop_login()
	end

	discover(opts.issuer, function(err, meta)
		if not meta then
			return on_done(err)
		elseif not (meta.authorization_endpoint and meta.token_endpoint) then
			return on_done("the issuer's metadata lists no endpoints")
		end
		local methods = meta.code_challenge_methods_supported
		if methods and not vim.tbl_contains(methods, "S256") then
			return on_done("the auth server does not support PKCE with S256")
		end

		local verifier, state = base64url(vim.uv.random(32)), base64url(vim.uv.random(16))
		local server, redirect_uri, lerr

		local function stop()
			if stop_login == stop then
				stop_login = nil
			end
			if server and not server:is_closing() then
				server:close()
			end
		end

		server, lerr = listen(opts.callback_port or 0, function(query)
			stop()
			-- Check the issuer first, even before an error.
			if query.iss and query.iss ~= opts.issuer then
				return on_done("the sign-in came back from the wrong issuer")
			elseif not query.iss and meta.authorization_response_iss_parameter_supported then
				return on_done("the sign-in came back without the issuer")
			elseif query.state ~= state then
				return on_done("the sign-in came back with the wrong state")
			elseif not query.code then
				return on_done(query.error_description or query.error or "the sign-in came back without a code")
			end
			request({
				method = "POST",
				url = meta.token_endpoint,
				form = {
					grant_type = "authorization_code",
					code = query.code,
					redirect_uri = redirect_uri,
					client_id = opts.client_id,
					code_verifier = verifier,
				},
			}, function(terr, data)
				if not data then
					return on_done(terr)
				end
				local _, serr = save(
					source,
					data,
					{ token_url = meta.token_endpoint, issuer = opts.issuer, client_id = opts.client_id }
				)
				on_done(serr)
			end)
		end)
		if not server then
			return on_done("no port for the callback: " .. lerr)
		end
		stop_login = stop

		redirect_uri = ("http://127.0.0.1:%d/callback"):format(server:getsockname().port)
		local _, oerr = vim.ui.open(meta.authorization_endpoint .. "?" .. http.query_string({
			response_type = "code",
			client_id = opts.client_id,
			redirect_uri = redirect_uri,
			scope = opts.scopes and table.concat(opts.scopes, " "),
			state = state,
			code_challenge = base64url(sha256(verifier)),
			code_challenge_method = "S256",
		}))
		if oerr then
			stop()
			on_done(oerr)
		end
	end)
end

---@param source LensHttpSource
---@param on_done fun(err: string|nil, token: string|nil)
function M.token(source, on_done)
	on_done = vim.schedule_wrap(on_done)
	local opts = source.oauth or {}
	local token = storage.read(path(source))
	-- A token from other settings may belong to another server.
	if not token or token.issuer ~= opts.issuer or token.client_id ~= opts.client_id then
		return on_done(signed_out(source))
	elseif not token.expires_at or token.expires_at > os.time() + LEEWAY then
		return on_done(nil, token.access_token)
	elseif not token.refresh_token then
		return on_done(signed_out(source, "the token expired"))
	end

	local waiting = refreshing[source.name]
	if waiting then
		waiting[#waiting + 1] = on_done
		return
	end
	waiting = { on_done }
	refreshing[source.name] = waiting
	request({
		method = "POST",
		url = token.token_url,
		form = { grant_type = "refresh_token", refresh_token = token.refresh_token, client_id = token.client_id },
	}, function(err, data)
		refreshing[source.name] = nil
		local fresh, serr
		if data then
			fresh, serr = save(source, data, token)
		end
		for _, done in ipairs(waiting) do
			if fresh then
				done(nil, fresh.access_token)
			else
				done(signed_out(source, err or serr))
			end
		end
	end)
end

---@param source LensHttpSource
function M.expire(source)
	local token = storage.read(path(source))
	if token then
		token.expires_at = 0
		storage.write(path(source), token)
	end
end

return M
