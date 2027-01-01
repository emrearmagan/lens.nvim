---@diagnostic disable: need-check-nil, duplicate-set-field
local support = require("spec.support.providers")

local last, search, serve = support.last, support.search, support.serve

after_each(support.restore)

describe("loki", function()
	local source = { name = "loki", type = "loki", url = "http://loki:3100" }

	-- Like Loki: `start` is inclusive, `end` exclusive, and `limit` counts entries.
	local entries = {}
	for i = 1, 30 do
		entries[i] =
			{ ts = string.format("17670000%02d000000000", i), line = string.format('level=info msg="line %d"', i) }
	end
	local function query_range(r)
		if r.url:find("/labels$") then
			return 200, { status = "success", data = { "app", "job" } }
		elseif r.query.query == "{bad" then
			return 400, "parse error at line 1, col 5: syntax error"
		end
		local start, stop = r.query.start, r.query["end"]
		local function within(ts)
			return #ts > #start or (#ts == #start and ts >= start)
		end
		local function before(ts)
			return #ts < #stop or (#ts == #stop and ts < stop)
		end
		local hits = {}
		for _, e in ipairs(entries) do
			if within(e.ts) and before(e.ts) then
				hits[#hits + 1] = e
			end
		end
		if r.query.direction == "backward" then
			local reversed = {}
			for i = #hits, 1, -1 do
				reversed[#reversed + 1] = hits[i]
			end
			hits = reversed
		end
		local values = {}
		for i = 1, math.min(r.query.limit, #hits) do
			values[i] = { hits[i].ts, hits[i].line }
		end
		return 200,
			{
				status = "success",
				data = {
					resultType = "streams",
					result = { { stream = { app = "api", job = "app" }, values = values } },
				},
			}
	end

	it("builds LogQL with label filters", function()
		serve(query_range)
		local function query(extra)
			search("loki", source, extra)
			return last().query.query
		end
		assert.are.equal(
			'{app="api"} | level = "error" | user_id != "7"',
			query({
				query = '{app="api"}',
				filters = { { field = "level", value = "error" }, { field = "user.id", value = 7, negate = true } },
			})
		)
		assert.are.equal('{job=~".+"}', query())
	end)

	it("warns about filters on fields that are no labels", function()
		serve(query_range)
		local level = { { field = "level", value = "info" } }
		local _, res = search("loki", source, { filters = level })
		assert.are.equal("level isn't a Loki label, add | json or | logfmt to filter on it", res.warning)

		_, res = search("loki", source, { query = '{app="api"} | logfmt', filters = level })
		assert.is_nil(res.warning)

		_, res = search("loki", source, { filters = { { field = "app", value = "api" } } })
		assert.is_nil(res.warning)
	end)

	it("searches streams and parses lines", function()
		serve(query_range)
		local err, res = search("loki", source, { size = 20, range = { from = 0 } })
		assert.are.equal(nil, err)
		assert.are.equal(20, #res.records)
		assert.are.equal("api", res.records[1].fields.app)
		assert.are.equal("info", res.records[1].fields.level)
		assert.are.equal("line 30", res.records[1].fields.msg)
		for i = 2, #res.records do
			assert.is_truthy(res.records[i - 1].time >= res.records[i].time)
		end
	end)

	it("reports query errors", function()
		serve(query_range)
		local err = search("loki", source, { query = "{bad" })
		assert.matches("parse error", err)
	end)

	it("pages both ways without repeating or skipping records", function()
		serve(query_range)
		for _, sort in ipairs({ "desc", "asc" }) do
			local range = { from = 0 }
			local _, first = search("loki", source, { size = 10, sort = sort, range = range })
			local _, second = search("loki", source, { size = 10, sort = sort, range = range, cursor = first.next })
			local _, both = search("loki", source, { size = 20, sort = sort, range = range })
			local function stamps(...)
				local out = {}
				for _, page in ipairs({ ... }) do
					for _, rec in ipairs(page.records) do
						out[#out + 1] = rec.raw.ts
					end
				end
				table.sort(out)
				return out
			end
			assert.are.same(stamps(both), stamps(first, second), sort)
		end
	end)

	it("keeps the stream apart from its metadata", function()
		serve(function()
			local meta = { structuredMetadata = { detected_level = "info" } }
			return 200,
				{
					status = "success",
					data = {
						resultType = "streams",
						encodingFlags = { "categorize-labels" },
						result = {
							{
								stream = { job = "app", app = "api" },
								values = { { entries[1].ts, entries[1].line, meta } },
							},
						},
					},
				}
		end)
		local _, res = search("loki", source, {})
		assert.are.equal("info", res.records[1].fields.detected_level)
		assert.are.same({ { field = "app", value = "api" }, { field = "job", value = "app" } }, res.records[1].stream)
		assert.are.equal("categorize-labels", last().headers["X-Loki-Response-Encoding-Flags"])
	end)

	it("searches and lists labels through mcp-grafana", function()
		local mcp = require("lens.providers.mcp")
		local real_call, calls = mcp.call, {}
		mcp.call = function(_, name, args, on_done)
			calls[#calls + 1] = { name = name, args = args }
			local streams = { { stream = { app = "api" }, values = { { entries[1].ts, entries[1].line } } } }
			local body = name == "list_loki_label_names" and { "app", "job" }
				or {
					status = "success",
					data = { resultType = "streams", result = streams },
					metadata = { resultsTruncated = true },
				}
			vim.schedule(function()
				on_done(nil, { content = { { type = "text", text = vim.json.encode(body) } } })
			end)
			return function() end
		end
		local over_mcp = vim.tbl_extend("force", source, { transport = { type = "mcp", datasource = "loki" } })
		local range = { from = 1767000000000, to = 1767000060000 }

		local err, res = search("loki", over_mcp, { size = 10, range = range })
		assert.is_nil(err)
		assert.are.equal("line 1", res.records[1].fields.msg)
		assert.are.equal(entries[1].ts, res.next)
		assert.are.same({
			datasourceUid = "loki",
			startRfc3339 = "2025-12-29T09:20:00.000000000Z",
			endRfc3339 = "2025-12-29T09:21:00.000000000Z",
			logql = '{job=~".+"}',
			limit = 10,
			direction = "backward",
			format = "loki",
		}, calls[1].args)

		local _, known =
			support.call(require("lens.providers").get("loki").fields, over_mcp, support.req({ range = range }))
		assert.are.equal("list_loki_label_names", calls[2].name)
		assert.are.equal("job", known[2].name)
		mcp.call = real_call
	end)

	it("counts logs per step with count_over_time", function()
		serve(function()
			local values = { { 1767000060, "3" }, { 1767000120, "5" } }
			return 200,
				{ status = "success", data = { resultType = "matrix", result = { { metric = {}, values = values } } } }
		end)
		local range = { from = 1767000000000, to = 1767000120000 }
		local histogram = require("lens.providers").get("loki").histogram
		local err, buckets = support.call(histogram, source, support.req({ range = range }), 60000)
		assert.is_nil(err)
		assert.are.equal('sum(count_over_time({job=~".+"} [60s]))', last().query.query)
		assert.are.equal(60, last().query.step)
		assert.are.same({ { time = 1767000000000, count = 3 }, { time = 1767000060000, count = 5 } }, buckets)
	end)
end)
