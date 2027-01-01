---@diagnostic disable: duplicate-set-field
local client = require("lens.providers.client")
local http = require("lens.core.http")

local real_request = http.request
local sent, statuses = {}, {}

before_each(function()
	sent, statuses = {}, {}
	http.request = function(opts, on_done)
		sent[#sent + 1] = opts
		on_done(nil, { status = statuses[#sent] or 200, body = "{}" })
		return function() end
	end
end)

after_each(function()
	http.request = real_request
end)

local function fetch(source, opts)
	local done, err, res
	client.fetch(source, "/api/x", opts or {}, function(e, r)
		done, err, res = true, e, r
	end)
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

describe("client", function()
	it("sends to the source's url with its TLS and timeout", function()
		fetch(
			{ name = "x", type = "loki", url = "http://loki/", insecure = true, timeout = 5 },
			{ query = { q = "a" } }
		)
		assert.are.same(
			{ url = "http://loki/api/x", query = { q = "a" }, headers = {}, insecure = true, timeout = 5 },
			sent[1]
		)
	end)

	it("sends the source's auth", function()
		local function auth(extra, opts)
			fetch(vim.tbl_extend("force", { name = "x", type = "loki", url = "http://loki" }, extra), opts)
			return sent[#sent].headers
		end
		local basic = auth({ auth = { type = "basic", username = "elastic", password = "pw" } })
		assert.are.equal("Basic " .. vim.base64.encode("elastic:pw"), basic.Authorization)
		assert.are.equal("ApiKey abc", auth({ auth = { type = "api_key", token = "abc" } }).Authorization)
		assert.are.equal("sid=1", auth({ auth = { type = "cookie", token = "sid=1" } }).Cookie)
		local tenant = auth({
			headers = {
				["X-Tenant"] = function()
					return "team-a"
				end,
			},
		})
		assert.are.equal("team-a", tenant["X-Tenant"])
		assert.is_nil(auth({}).Authorization)
		assert.are.equal("b", auth({ headers = { X = "a" } }, { headers = { X = "b" } }).X)
	end)

	it("asks secret functions again after a 401", function()
		statuses = { 401, 200 }
		local calls = 0
		local source = {
			name = "x",
			type = "loki",
			url = "http://loki",
			auth = {
				type = "bearer",
				token = function()
					calls = calls + 1
					return "token-" .. calls
				end,
			},
		}
		local _, res = fetch(source)
		assert.are.equal(401, res.status)
		fetch(source)
		fetch(source)
		assert.are.same(
			{ "Bearer token-1", "Bearer token-2", "Bearer token-2" },
			vim.tbl_map(function(r)
				return r.headers.Authorization
			end, sent)
		)
	end)

	it("signs oauth sources' requests and refreshes after a 401", function()
		local oauth = require("lens.core.oauth")
		local expired = 0
		oauth.token = function(_, on_done)
			vim.schedule(function()
				on_done(nil, "tok")
			end)
		end
		oauth.expire = function()
			expired = expired + 1
		end
		statuses = { 401 }
		local source = { name = "x", type = "loki", url = "http://loki", auth = { type = "oauth" } }
		local _, res = fetch(source)
		assert.are.equal(401, res.status)
		assert.are.equal("Bearer tok", sent[1].headers.Authorization)
		assert.are.equal(1, expired)
	end)

	it("reports a missing url or token and failing secret functions", function()
		local source = { name = "x", type = "loki", url = "http://loki" }
		assert.matches("needs `url`", (fetch({ name = "x", type = "loki" })))
		assert.matches("needs `token`", (fetch(vim.tbl_extend("force", source, { auth = { type = "bearer" } }))))
		local failing = vim.tbl_extend("force", source, {
			auth = {
				type = "api_key",
				token = function()
					error("no key in the keychain")
				end,
			},
		})
		assert.matches("no key in the keychain", (fetch(failing)))
		assert.are.same({}, sent)
	end)
end)
