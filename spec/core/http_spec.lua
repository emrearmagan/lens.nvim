---@diagnostic disable: need-check-nil
local http = require("lens.core.http")

local servers = {}

after_each(function()
	for _, s in ipairs(servers) do
		s:close()
	end
	servers = {}
end)

---A local HTTP server that keeps the raw requests.
---@return string url
---@return string[] sent
local function serve()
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
				local reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
				client:write(reply, function()
					client:close()
				end)
			end
		end)
	end)
	servers[#servers + 1] = tcp
	return "http://127.0.0.1:" .. tcp:getsockname().port, sent
end

local function request(opts)
	local done, err, res
	http.request(opts, function(e, r)
		done, err, res = true, e, r
	end)
	assert.is_true(vim.wait(5000, function()
		return done
	end, 10))
	return err, res
end

local function header(raw, name)
	return raw:match("\r\n" .. vim.pesc(name) .. ": ([^\r]*)")
end

describe("http", function()
	it("sends the path, query, headers and body", function()
		local url, sent = serve()
		local err, res = request({
			method = "POST",
			url = url .. "/api/x",
			query = { q = 'a b"' },
			headers = { ["X-Test"] = 'a "b" \\ c' },
			json = { n = 1 },
		})
		assert.is_nil(err)
		assert.are.same({ 200, "{}" }, { res.status, res.body })
		assert.are.same({ "2" }, res.headers["content-length"])
		assert.are.equal("POST /api/x?q=a%20b%22 HTTP/1.1", sent[1]:match("^[^\r]+"))
		assert.are.equal('a "b" \\ c', header(sent[1], "X-Test"))
		assert.are.equal('{"n":1}', sent[1]:match("\r\n\r\n(.*)$"))
	end)

	it("reports connection errors", function()
		assert.matches("Failed to connect", (request({ url = "http://127.0.0.1:1" })))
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
