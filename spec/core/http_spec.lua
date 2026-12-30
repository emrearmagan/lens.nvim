---@diagnostic disable: need-check-nil
local http = require("lens.core.http")

local servers = {}

after_each(function()
	for _, s in ipairs(servers) do
		s:close()
	end
	servers = {}
end)

---A local HTTP server that keeps the raw requests. The n-th request gets statuses[n], or the last one.
---@param statuses integer[]
---@return string url
---@return string[] sent
local function serve(statuses)
	local sent = {}
	local tcp = vim.uv.new_tcp()
	tcp:bind("127.0.0.1", 0)
	tcp:listen(16, function()
		local client = vim.uv.new_tcp()
		tcp:accept(client)
		local data, answered = "", false
		client:read_start(function(_, chunk)
			data = data .. (chunk or "")
			local head, body = data:match("^(.-)\r\n\r\n(.*)$")
			local length = head and tonumber(head:match("\r\n[Cc]ontent%-[Ll]ength: (%d+)")) or 0
			if head and #body >= length and not answered then
				answered = true
				sent[#sent + 1] = data
				local status = statuses[#sent] or statuses[#statuses]
				local reply = "HTTP/1.1 %d X\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
				client:write(reply:format(status), function()
					client:close()
				end)
			end
		end)
	end)
	servers[#servers + 1] = tcp
	return "http://127.0.0.1:" .. tcp:getsockname().port, sent
end

local function fetch(source, path, opts)
	local done, err, res
	http.fetch(source, path or "/", opts or {}, function(e, r)
		done, err, res = true, e, r
	end)
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

local function header(request, name)
	return request:match("\r\n" .. vim.pesc(name) .. ": ([^\r]*)")
end

describe("http", function()
	it("sends the path, query, headers and body", function()
		local url, sent = serve({ 200 })
		local err, res = fetch({ name = "x", type = "loki", url = url .. "/" }, "/api/x", {
			method = "POST",
			query = { q = 'a b"' },
			headers = { ["X-Test"] = 'a "b" \\ c' },
			json = { n = 1 },
		})
		assert.is_nil(err)
		assert.are.same({ 200, "{}" }, { res.status, res.body })
		assert.are.equal("POST /api/x?q=a%20b%22 HTTP/1.1", sent[1]:match("^[^\r]+"))
		assert.are.equal('a "b" \\ c', header(sent[1], "X-Test"))
		assert.are.equal('{"n":1}', sent[1]:match("\r\n\r\n(.*)$"))
	end)

	it("sends the source's auth", function()
		local url, sent = serve({ 200 })
		local function auth(extra)
			fetch(vim.tbl_extend("force", { name = "x", type = "loki", url = url }, extra))
			return sent[#sent]
		end
		local basic = auth({ auth_method = "basic", basic = { username = "elastic", password = "pw" } })
		assert.are.equal("Basic " .. vim.base64.encode("elastic:pw"), header(basic, "Authorization"))
		assert.are.equal("ApiKey abc", header(auth({ auth_method = "api_key", token = "abc" }), "Authorization"))
		assert.are.equal("sid=1", header(auth({ auth_method = "cookie", token = "sid=1" }), "Cookie"))
		local tenant = auth({
			headers = {
				["X-Tenant"] = function()
					return "team-a"
				end,
			},
		})
		assert.are.equal("team-a", header(tenant, "X-Tenant"))
		assert.is_nil(header(auth({ token = "abc" }), "Authorization"))
	end)

	it("asks secret functions again after a 401", function()
		local url, sent = serve({ 401, 200 })
		local calls = 0
		local source = {
			name = "x",
			type = "loki",
			url = url,
			auth_method = "bearer",
			token = function()
				calls = calls + 1
				return "token-" .. calls
			end,
		}
		local _, res = fetch(source)
		assert.are.equal(401, res.status)
		fetch(source)
		fetch(source)
		assert.are.same(
			{ "Bearer token-1", "Bearer token-2", "Bearer token-2" },
			{ header(sent[1], "Authorization"), header(sent[2], "Authorization"), header(sent[3], "Authorization") }
		)
	end)

	it("reports a missing url or token and failing secret functions", function()
		local source = { name = "x", type = "loki", url = "http://127.0.0.1:1" }
		assert.matches("needs `url`", (fetch({ name = "x", type = "loki" })))
		assert.matches("needs `token`", (fetch(vim.tbl_extend("force", source, { auth_method = "bearer" }))))
		local failing = vim.tbl_extend("force", source, {
			auth_method = "api_key",
			token = function()
				error("no key in the keychain")
			end,
		})
		assert.matches("no key in the keychain", (fetch(failing)))
	end)

	it("reports connection errors", function()
		assert.matches("Failed to connect", (fetch({ name = "x", type = "loki", url = "http://127.0.0.1:1" })))
	end)

	it("turns an error response into one line of text", function()
		local page = "<html>\n  <head><title>502 Bad Gateway</title></head>\n</html>"
		assert.are.equal("HTTP 502: 502 Bad Gateway", http.error({ status = 502, body = page }))
		assert.are.equal(
			'HTTP 400: {"error": "bad query"}',
			http.error({ status = 400, body = '{"error":\n "bad query"}' })
		)
	end)
end)
