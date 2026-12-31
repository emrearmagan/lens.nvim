---@diagnostic disable: duplicate-set-field, need-check-nil
local http = require("lens.core.http")
local oauth = require("lens.core.oauth")
local storage = require("lens.core.storage")

local real_request, real_open = http.request, vim.ui.open
local sent, routes, meta

local ISSUER = "https://auth.test/tenant"

local source = {
	name = "oauth-spec",
	type = "kibana",
	url = "https://kibana.test",
	auth_method = "oauth",
	oauth = { issuer = ISSUER, client_id = "lens", scopes = { "openid" } },
}

before_each(function()
	vim.fn.delete(vim.fn.stdpath("data") .. "/lens/oauth", "rf")
	sent = {}
	meta = {
		issuer = ISSUER,
		authorization_endpoint = "https://auth.test/authorize",
		token_endpoint = "https://auth.test/token",
		code_challenge_methods_supported = { "plain", "S256" },
	}
	routes = {
		["https://auth.test/.well-known/oauth-authorization-server/tenant"] = false,
		["https://auth.test/tenant/.well-known/openid-configuration"] = meta,
		["https://auth.test/token"] = {
			access_token = "at-1",
			token_type = "Bearer",
			refresh_token = "rt-1",
			expires_in = 300,
		},
	}
	http.request = function(opts, on_done)
		sent[#sent + 1] = opts
		local body = routes[opts.url]
		vim.schedule(function()
			on_done(nil, { status = body and 200 or 404, body = vim.json.encode(body or {}) })
		end)
		return function() end
	end
end)

after_each(function()
	http.request, vim.ui.open = real_request, real_open
end)

local function wait(fn, ...)
	local done, err, res
	fn(..., function(e, r)
		done, err, res = true, e, r
	end)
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

describe("oauth", function()
	it("signs in in the browser with PKCE and keeps the token", function()
		local auth = browser("&code=c-1&" .. http.query_string({ iss = ISSUER }))

		assert.is_nil((wait(oauth.login, source)))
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

	it("refuses metadata for another issuer", function()
		meta.issuer = "https://evil.test"
		assert.matches("issuer https://evil%.test", (wait(oauth.login, source)))
	end)

	it("refuses an auth server without S256", function()
		meta.code_challenge_methods_supported = { "plain" }
		assert.matches("S256", (wait(oauth.login, source)))
	end)

	it("refuses a sign-in that came back from the wrong issuer", function()
		browser("&code=c-1&iss=https%3A%2F%2Fevil.test")
		assert.matches("wrong issuer", (wait(oauth.login, source)))

		meta.authorization_response_iss_parameter_supported = true
		browser("&code=c-1")
		assert.matches("without the issuer", (wait(oauth.login, source)))
		assert.matches("Not signed in", (wait(oauth.token, source)))
	end)

	it("refreshes a token that ran out once for everyone waiting", function()
		storage.write("oauth/oauth-spec.json", {
			access_token = "old",
			refresh_token = "rt-1",
			expires_at = os.time() - 1,
			token_url = "https://auth.test/token",
			issuer = ISSUER,
			client_id = "lens",
		})
		routes["https://auth.test/token"] = { access_token = "at-2", token_type = "bearer", expires_in = 300 }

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
		wait(oauth.token, source)
		assert.are.equal(2, #sent)
		assert.are.equal("rt-1", sent[2].form.refresh_token)
	end)

	it("asks to sign in without a token, after a failed refresh or when the settings changed", function()
		assert.matches("Not signed in to oauth%-spec, run :Lens auth oauth%-spec", (wait(oauth.token, source)))

		local token = {
			access_token = "old",
			refresh_token = "rt-1",
			expires_at = 0,
			token_url = "https://auth.test/refresh-gone",
			issuer = ISSUER,
			client_id = "lens",
		}
		storage.write("oauth/oauth-spec.json", token)
		assert.matches("Not signed in", (wait(oauth.token, source)))

		token.expires_at, token.client_id = nil, "other"
		storage.write("oauth/oauth-spec.json", token)
		assert.matches("Not signed in", (wait(oauth.token, source)))
	end)
end)
