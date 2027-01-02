-- OAuth sign-in for sources with `auth = { type = "oauth" }`.
--
-- Usage:
--   oauth.login(source, on_code, on_done)   sign in through the browser, on_code gets the code of the device flow
--   oauth.token(source, on_done)            get a valid access token, refreshed if it expired
--   oauth.expire(source)                    mark the token expired, the next request refreshes it

local http = require("lens.core.http")
local logger = require("lens.core.logger")
local storage = require("lens.core.storage")

---@class LensOAuth
---@field type "oauth"
---@field issuer? string Without it, the source has to name its auth server
---@field client_id string
---@field flow? "browser"|"device" "browser" by default
---@field redirect_uri? string
---@field scopes? string[]

---@class LensOAuthToken
---@field access_token string
---@field refresh_token? string
---@field expires_at? integer
---@field token_url string
---@field resource? string
---@field url string
---@field issuer? string
---@field client_id string

---@class LensOAuthTarget
---@field issuer string
---@field resource? string
---@field scope? string

local M = {}

local LEEWAY = 30
local DEVICE_GRANT = "urn:ietf:params:oauth:grant-type:device_code"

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

---@param url string
---@param form? table<string, any> Sends a POST
---@param on_done fun(err: string|nil, data: table)
local function request(url, form, on_done)
	http.request({ url = url, form = form }, function(err, res)
		local data = res and http.json(res.body) or {}
		if res and res.status < 400 then
			return on_done(nil, data)
		end
		on_done(data.error_description or data.error or err or http.error(res), data)
	end)
end

---@param header string
---@param name string
---@return string|nil
local function auth_param(header, name)
	return header:match("[%s,]" .. name .. '="([^"]*)"') or header:match("[%s,]" .. name .. "=([^%s,]+)")
end

---Asks the urls in turn until one answers with metadata that `check` accepts.
---@param urls string[]
---@param check fun(meta: table): string|nil
---@param on_done fun(err: string|nil, meta: table|nil)
local function first(urls, check, on_done)
	local function try(i, last_err)
		if not urls[i] then
			return on_done(last_err)
		end
		request(urls[i], nil, function(err, meta)
			local bad = not err and check(meta)
			if not err and not bad then
				return on_done(nil, meta)
			end
			try(i + 1, bad or last_err or err)
		end)
	end
	try(1)
end

---@param issuer string
---@param on_done fun(err: string|nil, meta: table|nil)
local function discover(issuer, on_done)
	local origin, host, rest = issuer:match("^(https?://([^/?#:]+)[^/?#]*)([^?#]*)$")
	if not origin or not (issuer:find("^https://") or host == "localhost" or host == "127.0.0.1") then
		return on_done("auth.issuer must be an https url, or http on localhost, without query or fragment")
	end
	rest = rest:gsub("/+$", "")
	first({
		origin .. "/.well-known/oauth-authorization-server" .. rest,
		origin .. "/.well-known/openid-configuration" .. rest,
		origin .. rest .. "/.well-known/openid-configuration",
	}, function(meta)
		if meta.issuer ~= issuer then
			return "the metadata is for issuer " .. tostring(meta.issuer)
		end
	end, on_done)
end

---Without an issuer, the source's resource metadata names the auth server.
---@param source LensHttpSource
---@param on_done fun(err: string|nil, target: LensOAuthTarget|nil)
local function find_target(source, on_done)
	local opts = source.auth or {}
	local scope = opts.scopes and table.concat(opts.scopes, " ")
	if opts.issuer then
		return on_done(nil, { issuer = opts.issuer, scope = scope })
	end

	local url = (source.url or ""):gsub("/+$", "")
	local origin, rest = url:match("^(https?://[^/?#]+)([^?#]*)$")
	if not origin then
		return on_done("OAuth needs `auth.issuer` or the source's `url`")
	end
	http.request({ url = url }, function(_, res)
		-- The 401 can link the metadata and name the scopes to ask for.
		local challenge = res and res.status == 401 and table.concat(res.headers["www-authenticate"] or {}, ", ") or ""
		local link = auth_param(challenge, "resource_metadata")
		local urls = link and { link }
			or {
				origin .. "/.well-known/oauth-protected-resource" .. rest,
				origin .. "/.well-known/oauth-protected-resource",
			}
		first(urls, function(meta)
			if (meta.resource or ""):gsub("/+$", "") ~= url then
				return "the resource metadata is for " .. tostring(meta.resource)
			elseif type(meta.authorization_servers) ~= "table" or not meta.authorization_servers[1] then
				return "the resource metadata names no auth server"
			end
		end, function(err, meta)
			if not meta then
				return on_done("No auth server found for the source, set `auth.issuer` (" .. err .. ")")
			end
			local supported = meta.scopes_supported and table.concat(meta.scopes_supported, " ")
			on_done(nil, {
				issuer = meta.authorization_servers[1],
				resource = meta.resource,
				scope = scope or auth_param(challenge, "scope") or supported,
			})
		end)
	end)
end

---@param source LensHttpSource
---@param base { token_url: string, resource?: string, refresh_token?: string } Its refresh token is kept when the server sends no new one
---@param data table
---@return string|nil err
local function save(source, base, data)
	if not data.access_token then
		return "the answer has no access token"
	end
	local opts = source.auth or {}
	storage.write(path(source), {
		access_token = data.access_token,
		refresh_token = data.refresh_token or base.refresh_token,
		expires_at = data.expires_in and os.time() + data.expires_in or nil,
		token_url = base.token_url,
		resource = base.resource,
		url = source.url,
		issuer = opts.issuer,
		client_id = opts.client_id,
	})
end

---@param port integer
---@param callback string The path
---@param on_query fun(query: table<string, string>)
---@return uv.uv_tcp_t|nil server
---@return string|nil err
local function listen(port, callback, on_query)
	local server = assert(vim.uv.new_tcp())
	local ok, err = server:bind("127.0.0.1", port)
	if ok then
		ok, err = server:listen(8, function()
			local conn = assert(vim.uv.new_tcp())
			server:accept(conn)
			conn:read_start(function(_, chunk)
				conn:read_stop()
				local query = chunk and chunk:match("^GET " .. vim.pesc(callback) .. "%?(%S*)")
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

---@param url string
---@param stop fun()
---@param on_done fun(err: string|nil)
local function start(url, stop, on_done)
	stop_login = stop
	local _, err = vim.ui.open(url)
	if err then
		stop()
		on_done(err)
	end
end

---@param source LensHttpSource
---@param opts LensOAuth
---@param target LensOAuthTarget
---@param meta table
---@param on_done fun(err: string|nil)
local function browser_login(source, opts, target, meta, on_done)
	local methods = meta.code_challenge_methods_supported
	-- A server found through the resource has to list S256.
	if (methods or target.resource) and not vim.tbl_contains(methods or {}, "S256") then
		return on_done("the auth server does not support PKCE with S256")
	end

	local host, port, callback = (opts.redirect_uri or "http://127.0.0.1:0/callback"):match(
		"^http://([^/:]+):(%d+)(/[^?#]*)$"
	)
	if not host then
		return on_done("auth.redirect_uri must look like http://127.0.0.1:8080/callback")
	end

	local verifier = base64url(vim.uv.random(32))
	local state = base64url(vim.uv.random(16))
	local server, redirect_uri, listen_err

	local function stop()
		if stop_login == stop then
			stop_login = nil
		end
		if server and not server:is_closing() then
			server:close()
		end
	end

	server, listen_err = listen(tonumber(port), callback, function(query)
		stop()
		-- Check the issuer first, even before an error.
		if query.iss and query.iss ~= meta.issuer then
			return on_done("the sign-in came back from the wrong issuer")
		elseif not query.iss and meta.authorization_response_iss_parameter_supported then
			return on_done("the sign-in came back without the issuer")
		elseif query.state ~= state then
			return on_done("the sign-in came back with the wrong state")
		elseif not query.code then
			return on_done(query.error_description or query.error or "the sign-in came back without a code")
		end
		local form = {
			grant_type = "authorization_code",
			code = query.code,
			redirect_uri = redirect_uri,
			client_id = opts.client_id,
			code_verifier = verifier,
			resource = target.resource,
		}
		request(meta.token_endpoint, form, function(err, data)
			on_done(err or save(source, { token_url = meta.token_endpoint, resource = target.resource }, data))
		end)
	end)
	if not server then
		return on_done("no port for the callback: " .. listen_err)
	end

	redirect_uri = ("http://%s:%d%s"):format(host, server:getsockname().port, callback)
	local url = meta.authorization_endpoint
		.. "?"
		.. http.query_string({
			response_type = "code",
			client_id = opts.client_id,
			redirect_uri = redirect_uri,
			scope = target.scope,
			state = state,
			code_challenge = base64url(sha256(verifier)),
			code_challenge_method = "S256",
			resource = target.resource,
		})
	start(url, stop, on_done)
end

---@param source LensHttpSource
---@param opts LensOAuth
---@param target LensOAuthTarget
---@param meta table
---@param on_code fun(code: string)
---@param on_done fun(err: string|nil)
local function device_login(source, opts, target, meta, on_code, on_done)
	local form = { client_id = opts.client_id, scope = target.scope, resource = target.resource }
	request(meta.device_authorization_endpoint, form, function(err, device)
		if err then
			return on_done(err)
		end

		local grant = {
			grant_type = DEVICE_GRANT,
			device_code = device.device_code,
			client_id = opts.client_id,
			resource = target.resource,
		}
		local function stop()
			if stop_login == stop then
				stop_login = nil
			end
		end
		local function poll(interval)
			vim.defer_fn(function()
				request(meta.token_endpoint, grant, function(terr, data)
					if stop_login ~= stop then
						return
					elseif data.error == "authorization_pending" then
						return poll(interval)
					elseif data.error == "slow_down" then
						return poll(interval + 5)
					end
					stop()
					on_done(terr or save(source, { token_url = meta.token_endpoint, resource = target.resource }, data))
				end)
			end, interval * 1000)
		end

		on_code(device.user_code)
		start(device.verification_uri_complete or device.verification_uri, stop, on_done)
		poll(device.interval or 5)
	end)
end

---@param source LensHttpSource
---@param on_code fun(code: string)
---@param on_done fun(err: string|nil)
function M.login(source, on_code, on_done)
	local function done(err)
		if err then
			logger.error("OAuth sign-in failed", { source = source.name, error = err })
		else
			logger.info("OAuth signed in", { source = source.name })
		end
		on_done(err)
	end

	local opts = (source.auth or {}) --[[@as LensOAuth]]
	if not opts.client_id then
		return done("OAuth needs `auth.client_id`")
	end
	if stop_login then
		stop_login()
	end

	local endpoint = opts.flow == "device" and "device_authorization_endpoint" or "authorization_endpoint"
	find_target(source, function(ferr, target)
		if not target then
			return done(ferr)
		end
		discover(target.issuer, function(err, meta)
			if not meta then
				return done(err)
			elseif not (meta[endpoint] and meta.token_endpoint) then
				return done("the issuer's metadata has no " .. endpoint .. " or token_endpoint")
			elseif opts.flow == "device" then
				return device_login(source, opts, target, meta, on_code, done)
			end
			browser_login(source, opts, target, meta, done)
		end)
	end)
end

---@param source LensHttpSource
---@param on_done fun(err: string|nil, token: string|nil)
function M.token(source, on_done)
	on_done = vim.schedule_wrap(on_done)
	local opts = source.auth or {}
	local token = storage.read(path(source))
	-- A token from other settings may belong to another server.
	if not token or token.issuer ~= opts.issuer or token.client_id ~= opts.client_id or token.url ~= source.url then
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
	local grant = {
		grant_type = "refresh_token",
		refresh_token = token.refresh_token,
		client_id = token.client_id,
		resource = token.resource,
	}
	request(token.token_url, grant, function(err, data)
		refreshing[source.name] = nil
		err = err or save(source, token, data)
		if err then
			logger.error("OAuth refresh failed", { source = source.name, error = err })
		end
		for _, done in ipairs(waiting) do
			if err then
				done(signed_out(source, err))
			else
				done(nil, data.access_token)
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
