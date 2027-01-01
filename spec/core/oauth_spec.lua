---@diagnostic disable: duplicate-set-field, need-check-nil
local http = require("lens.core.http")
local oauth = require("lens.core.oauth")
local storage = require("lens.core.storage")

local real_request, real_open = http.request, vim.ui.open
local sent, routes

local ISSUER = "https://auth.test/tenant"
local DISCOVERY = "https://auth.test/tenant/.well-known/openid-configuration"
local META = {
	issuer = ISSUER,
	authorization_endpoint = "https://auth.test/authorize",
	device_authorization_endpoint = "https://auth.test/device",
	token_endpoint = "https://auth.test/token",
}

local source = {
	name = "oauth-spec",
	type = "kibana",
	url = "https://kibana.test",
	auth = { type = "oauth", issuer = ISSUER, client_id = "lens", scopes = { "openid" } },
}
local device_source = vim.tbl_deep_extend("force", source, { auth = { flow = "device" } })

before_each(function()
	vim.fn.delete(vim.fn.stdpath("data") .. "/lens/oauth", "rf")
	sent = {}
	routes = {}
	-- Each url answers its bodies in order. A body with `error` is a 400, `status` and `headers` set them.
	http.request = function(opts, on_done)
		sent[#sent + 1] = opts
		local body = table.remove(routes[opts.url] or {}, 1)
		vim.schedule(function()
			local status = not body and 404 or body.status or body.error and 400 or 200
			on_done(nil, { status = status, headers = body and body.headers or {}, body = vim.json.encode(body or {}) })
		end)
		return function() end
	end
end)

after_each(function()
	http.request, vim.ui.open = real_request, real_open
end)

local function wait(fn, ...)
	local args = { ... }
	local done, err, res
	args[#args + 1] = function(e, r)
		done = true
		err = e
		res = r
	end
	fn(unpack(args))
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

---@param url string
---@return table<string, string>
local function query(url)
	local params = {}
	for key, value in url:match("%?(.*)"):gmatch("([^&=]+)=([^&]*)") do
		params[key] = value:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end)
	end
	return params
end

---@param extra string
---@return table
local function browser(extra)
	local auth = {}
	vim.ui.open = function(url)
		for key, value in pairs(query(url)) do
			auth[key] = value
		end
		local back = auth.redirect_uri .. "?state=" .. auth.state .. extra
		vim.system({ "curl", "-s", back })
		return {}
	end
	return auth
end

local function expired_token(url)
	storage.write("oauth/oauth-spec.json", {
		access_token = "old",
		refresh_token = "rt-1",
		expires_at = os.time() - 1,
		token_url = url,
		url = "https://kibana.test",
		issuer = ISSUER,
		client_id = "lens",
	})
end

describe("oauth", function()
	it("signs in in the browser with PKCE and keeps the token", function()
		routes[DISCOVERY] = { META }
		routes["https://auth.test/token"] = { { access_token = "at-1", refresh_token = "rt-1", expires_in = 300 } }
		local auth = browser("&code=c-1&" .. http.query_string({ iss = ISSUER }))

		assert.is_nil((wait(oauth.login, source, function() end)))
		assert.matches("^http://127%.0%.0%.1:%d+/callback$", auth.redirect_uri)
		assert.are.equal("lens", auth.client_id)
		assert.are.equal("openid", auth.scope)
		assert.are.equal("S256", auth.code_challenge_method)

		local form = sent[#sent].form
		assert.are.equal("authorization_code", form.grant_type)
		assert.are.equal("c-1", form.code)
		assert.are.equal(auth.redirect_uri, form.redirect_uri)
		local digest = vim.fn.sha256(form.code_verifier):gsub("%x%x", function(hex)
			return string.char(tonumber(hex, 16))
		end)
		local challenge = vim.base64.encode(digest):gsub("%+", "-"):gsub("/", "_"):gsub("=", "")
		assert.are.equal(auth.code_challenge, challenge)

		local _, token = wait(oauth.token, source)
		assert.are.equal("at-1", token)
	end)

	it("signs in with the device flow and keeps the token", function()
		routes[DISCOVERY] = { META }
		routes["https://auth.test/device"] = {
			{ device_code = "dc", user_code = "ABCD", verification_uri = "https://auth.test/activate", interval = 0 },
		}
		routes["https://auth.test/token"] = {
			{ error = "authorization_pending" },
			{ access_token = "at-1", refresh_token = "rt-1", expires_in = 300 },
		}
		local opened
		vim.ui.open = function(url)
			opened = url
			return {}
		end

		local code
		assert.is_nil((wait(oauth.login, device_source, function(c)
			code = c
		end)))
		assert.are.equal("ABCD", code)
		assert.are.equal("https://auth.test/activate", opened)
		assert.are.same({ client_id = "lens", scope = "openid" }, sent[4].form)
		assert.are.equal(6, #sent)
		assert.are.equal("dc", sent[6].form.device_code)

		local _, token = wait(oauth.token, device_source)
		assert.are.equal("at-1", token)
	end)

	it("finds the auth server through the source and asks for a token for it", function()
		local api = vim.tbl_extend(
			"force",
			source,
			{ url = "https://logs.test/api", auth = { type = "oauth", client_id = "lens" } }
		)
		local meta_url = "https://logs.test/.well-known/oauth-protected-resource/api"
		local challenge = 'Bearer error="invalid_token", resource_metadata="' .. meta_url .. '", scope="logs"'
		routes["https://logs.test/api"] = { { status = 401, headers = { ["www-authenticate"] = { challenge } } } }
		routes[meta_url] = { { resource = "https://logs.test/api", authorization_servers = { ISSUER } } }
		routes[DISCOVERY] = { vim.tbl_extend("force", META, { code_challenge_methods_supported = { "S256" } }) }
		routes["https://auth.test/token"] = { { access_token = "at-1", expires_in = 300 } }
		local auth = browser("&code=c-1")

		assert.is_nil((wait(oauth.login, api, function() end)))
		assert.are.equal("https://logs.test/api", auth.resource)
		assert.are.equal("logs", auth.scope)
		assert.are.equal("https://logs.test/api", sent[#sent].form.resource)
		local _, token = wait(oauth.token, api)
		assert.are.equal("at-1", token)
	end)

	it("refuses resource metadata for another resource", function()
		local api = vim.tbl_extend(
			"force",
			source,
			{ url = "https://logs.test/api", auth = { type = "oauth", client_id = "lens" } }
		)
		routes["https://logs.test/.well-known/oauth-protected-resource/api"] = {
			{ resource = "https://evil.test/api", authorization_servers = { ISSUER } },
		}
		assert.matches("is for https://evil%.test/api", (wait(oauth.login, api, function() end)))
	end)

	it("refuses metadata for another issuer", function()
		routes[DISCOVERY] = { { issuer = "https://evil.test" } }
		assert.matches("issuer https://evil%.test", (wait(oauth.login, source, function() end)))
	end)

	it("takes http issuers only on localhost", function()
		local remote = vim.tbl_deep_extend("force", source, { auth = { issuer = "http://auth.test" } })
		assert.matches("https", (wait(oauth.login, remote, function() end)))

		local loopback =
			vim.tbl_deep_extend("force", source, { auth = { issuer = "http://localhost:8180/realms/lens" } })
		wait(oauth.login, loopback, function() end)
		assert.are.equal("http://localhost:8180/.well-known/oauth-authorization-server/realms/lens", sent[1].url)
	end)

	it("refreshes a token that ran out once for everyone waiting", function()
		expired_token("https://auth.test/token")
		routes["https://auth.test/token"] = {
			{ access_token = "at-2", expires_in = 300 },
			{ access_token = "at-3", expires_in = 300 },
		}

		local tokens = {}
		for i = 1, 2 do
			oauth.token(source, function(_, token)
				tokens[i] = token
			end)
		end
		assert.is_true(vim.wait(5000, function()
			return #tokens == 2
		end, 10))
		assert.are.same({ "at-2", "at-2" }, tokens)
		assert.are.equal(1, #sent)
		assert.are.same({ grant_type = "refresh_token", refresh_token = "rt-1", client_id = "lens" }, sent[1].form)

		oauth.expire(source)
		local _, token = wait(oauth.token, source)
		assert.are.equal("at-3", token)
		assert.are.equal("rt-1", sent[2].form.refresh_token)
	end)

	it("asks to sign in without a token, after a failed refresh or when the settings changed", function()
		assert.matches("Not signed in to oauth%-spec, run :Lens auth oauth%-spec", (wait(oauth.token, source)))

		expired_token("https://auth.test/refresh-gone")
		assert.matches("Not signed in", (wait(oauth.token, source)))

		local token = storage.read("oauth/oauth-spec.json")
		token.expires_at = nil
		token.client_id = "other"
		storage.write("oauth/oauth-spec.json", token)
		assert.matches("Not signed in", (wait(oauth.token, source)))
	end)
end)
