---@diagnostic disable: need-check-nil, duplicate-set-field
local providers = require("lens.providers")
local support = require("spec.support.providers")

local call, last, req, search, serve = support.call, support.last, support.req, support.search, support.serve

after_each(support.restore)

describe("victorialogs", function()
	local source = { name = "vl", type = "victorialogs", url = "http://vl:9428" }
	it("builds LogsQL with filters, sort and paging", function()
		serve(function()
			return 200, ""
		end)
		local function query(extra)
			search("victorialogs", source, extra)
			return last().form.query
		end
		assert.are.equal(
			'(error) service:="api" -level:="debug" | sort by (_time) desc | offset 20 | limit 10',
			query({
				query = "error",
				cursor = 20,
				filters = {
					{ field = "service", value = "api" },
					{ field = "level", value = "debug", negate = true },
				},
			})
		)
		assert.are.equal("* | sort by (_time) desc | limit 10", query())
		assert.are.equal(
			"(_time:5m) | stats count() | sort by (_time) desc | limit 10",
			query({ query = "_time:5m | stats count()" })
		)
		assert.are.equal('("a|b") | sort by (_time) desc | limit 10', query({ query = '"a|b"' }))
		assert.are.equal(
			'_stream:{app="api"} -_stream_id:01 * | sort by (_time) desc | limit 10',
			query({
				filters = {
					{ field = "_stream", value = '{app="api"}' },
					{ field = "_stream_id", value = "01", negate = true },
					{ field = "_time" },
				},
			})
		)
	end)

	it("reads JSON lines", function()
		serve(function()
			local lines = {}
			for i = 1, 5 do
				lines[i] =
					vim.json.encode({ _time = "2026-12-28T10:00:0" .. i .. "Z", _msg = "line " .. i, level = "info" })
			end
			return 200, table.concat(lines, "\n")
		end)
		local err, res = search("victorialogs", source, { size = 5 })
		assert.are.equal(nil, err)
		assert.are.equal("http://vl:9428/select/logsql/query", last().url)
		assert.are.equal(5, #res.records)
		assert.are.equal("line 1", res.records[1].fields._msg)
		assert.is_truthy(res.records[1].time)
		assert.are.equal(5, res.next)
	end)

	it("reports query errors", function()
		serve(function()
			return 400, "cannot parse query"
		end)
		local err = search("victorialogs", source, { query = "((" })
		assert.matches("HTTP 400: cannot parse query", err)
	end)

	it("searches and lists fields through the MCP server", function()
		local mcp = require("lens.providers.mcp")
		local real_call, calls = mcp.call, {}
		mcp.call = function(_, name, args, on_done)
			calls[#calls + 1] = { name = name, args = args }
			local body = name == "query" and { _time = "2026-12-28T10:00:01Z", _msg = "hi" }
				or { values = { { value = "_msg", hits = 1 } } }
			vim.schedule(function()
				on_done(nil, { content = { { type = "text", text = vim.json.encode(body) } } })
			end)
			return function() end
		end
		local over_mcp = vim.tbl_extend("force", source, { transport = { type = "mcp" }, account_id = 3 })

		local err, res = search("victorialogs", over_mcp)
		assert.is_nil(err)
		assert.are.equal("hi", res.records[1].fields._msg)
		assert.are.equal("query", calls[1].name)
		assert.are.equal("* | sort by (_time) desc | limit 10", calls[1].args.query)
		assert.are.equal("3:0", calls[1].args.tenant)

		local _, known = call(providers.get("victorialogs").fields, over_mcp, req())
		assert.are.equal("field_names", calls[2].name)
		assert.are.equal("_msg", known[1].name)
		mcp.call = real_call
	end)

	it("lists the fields of the logs the search reads", function()
		serve(function()
			return 200, { values = { { value = "_msg", hits = 3 }, { value = "level", hits = 2 } } }
		end)
		local filters = { { field = "level", value = "error" } }
		local _, known =
			call(providers.get("victorialogs").fields, source, req({ query = "app | limit 5", filters = filters }))
		assert.are.same(
			{ "_msg", "level" },
			vim.tbl_map(function(f)
				return f.name
			end, known)
		)
		assert.are.equal('(app) level:="error"', last().form.query)
	end)

	it("counts logs per step with hits", function()
		serve(function()
			local timestamps = { "2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z" }
			return 200, { hits = { { fields = {}, timestamps = timestamps, values = { 4, 6 }, total = 10 } } }
		end)
		local err, buckets = call(providers.get("victorialogs").histogram, source, req({ query = "error" }), 60000)
		assert.is_nil(err)
		assert.are.equal("http://vl:9428/select/logsql/hits", last().url)
		assert.are.same({ query = "(error)", step = "60000ms" }, last().form)
		assert.are.same({ { time = 1767225600000, count = 4 }, { time = 1767225660000, count = 6 } }, buckets)
	end)
end)
