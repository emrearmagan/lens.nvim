---@diagnostic disable: need-check-nil, duplicate-set-field, undefined-field
local providers = require("lens.providers")
local support = require("spec.support.providers")

local call, last, req, search, serve = support.call, support.last, support.req, support.search, support.serve

after_each(support.restore)

---@param n integer
---@return table
local function es_hits(n, total)
	local hits = {}
	for i = 1, n do
		hits[i] = {
			_id = "doc-" .. i,
			_index = "logs-app",
			sort = { 1767000000000 - i, i },
			_source = {
				["@timestamp"] = string.format("2026-12-28T10:00:%02dZ", 60 - i),
				log = { level = i == 1 and "error" or "info" },
				message = "line " .. i,
			},
		}
	end
	return { _shards = { total = 1, failed = 0 }, hits = { total = { value = total, relation = "eq" }, hits = hits } }
end

describe("elasticsearch", function()
	local source = { name = "es", type = "elasticsearch", url = "http://es:9200", index = "logs-*" }
	it("compiles KQL like Kibana", function()
		serve(function()
			return 200, es_hits(0, 0)
		end)
		search("elasticsearch", source, {
			query = "service.name: checkout and not log.level: info",
			filters = { { field = "host", value = "a", negate = true } },
		})
		local body = last().json
		local must = body.query.bool.must[1]
		assert.are.same({ match = { ["service.name"] = { query = "checkout", lenient = true } } }, must.bool.filter[1])
		assert.are.same(
			{ bool = { must_not = { { match = { ["log.level"] = { query = "info", lenient = true } } } } } },
			must.bool.filter[2]
		)
		assert.are.same({ { match_phrase = { host = "a" } } }, body.query.bool.must_not)
		assert.are.equal("desc", body.sort[1]["@timestamp"].order)
		search("elasticsearch", source, { query = "a:b AND c", language = "lucene" })
		assert.are.equal("a:b AND c", last().json.query.bool.must[1].query_string.query)
		local err = search("elasticsearch", source, { query = "a: (b" })
		assert.matches("expected", err)
	end)

	it("reads hits, totals and the next page", function()
		serve(function()
			return 200, es_hits(11, 300)
		end)
		local err, res = search("elasticsearch", source, { cursor = { 1767000000020, 20 } })
		assert.are.equal(nil, err)
		assert.are.equal("http://es:9200/logs-*/_search?ignore_unavailable=true", last().url)
		assert.are.same({ 1767000000020, 20 }, last().json.search_after)
		assert.are.equal(11, last().json.size)
		assert.is_true(last().json.track_total_hits)
		assert.are.equal(10, #res.records)
		assert.are.equal("doc-1", res.records[1].id)
		assert.are.equal("error", res.records[1].fields["log.level"])
		assert.are.equal("logs-app", res.records[1].fields._index)
		assert.is_truthy(res.records[1].time > res.records[2].time)
		assert.are.equal(300, res.total)
		assert.are.same({ 1766999999990, 10 }, res.next)
		serve(function()
			return 200, es_hits(10, 10)
		end)
		local _, short = search("elasticsearch", source)
		assert.are.equal(nil, last().json.search_after)
		assert.are.equal(10, #short.records)
		assert.are.equal(nil, short.next)
	end)

	it("goes through the Kibana console proxy", function()
		serve(function()
			return 200, es_hits(2, 2)
		end)
		local kib = { name = "kib", type = "kibana", url = "http://kibana:5601/", space = "ops", index = "logs-*" }
		local err, res = search("kibana", kib)
		assert.are.equal(nil, err)
		assert.are.equal(2, #res.records)
		assert.are.equal("http://kibana:5601/s/ops/api/console/proxy", last().url)
		assert.are.same({ path = "/logs-*/_search?ignore_unavailable=true", method = "POST" }, last().query)
		assert.are.equal("true", last().headers["kbn-xsrf"])
		assert.are.equal("Kibana", last().headers["x-elastic-internal-origin"])
	end)

	it("shows readable errors", function()
		serve(function()
			return 400,
				{
					error = {
						type = "search_phase_execution_exception",
						reason = "all shards failed",
						failed_shards = {
							{
								reason = {
									type = "query_shard_exception",
									reason = "Failed to parse query [foo:(]",
									caused_by = { type = "parse_exception", reason = "Cannot parse 'foo:('" },
								},
							},
						},
					},
				}
		end)
		local err = search("elasticsearch", source, { query = "foo:(", language = "lucene" })
		assert.matches("query_shard_exception %(400%): Failed to parse query", err)
		assert.matches("Cannot parse", err)

		serve(function()
			return 400,
				{ statusCode = 400, error = "Bad Request", message = "[request body]: expected value at line 1" }
		end)
		err = search("kibana", { type = "kibana", url = "http://kibana:5601", index = "logs-*" }, {})
		assert.are.equal("HTTP 400: [request body]: expected value at line 1", err)
	end)

	it("searches through the search tool of an MCP server", function()
		local mcp = require("lens.providers.mcp")
		local real_call, args, answer = mcp.call, nil, nil
		mcp.call = function(_, name, build, on_done)
			assert.are.equal("search", name)
			args = build({ properties = { index = { type = "string" }, query_body = { type = "object" } } })
			vim.schedule(function()
				on_done(nil, answer)
			end)
			return function() end
		end
		local over_mcp = vim.tbl_extend("force", source, { transport = { type = "mcp" } })

		answer = { content = { { type = "text", text = vim.json.encode(es_hits(2, 2)) } } }
		local err, res = search("elasticsearch", over_mcp)
		assert.is_nil(err)
		assert.are.equal(2, #res.records)
		assert.are.equal("logs-*", args.index)
		assert.are.equal(11, args.query_body.size)

		answer = { content = { { type = "text", text = "Found 2 documents" } } }
		assert.matches("has to return the Elasticsearch response", (search("elasticsearch", over_mcp)))

		local buckets = {
			{ key = "logs-app", doc_count = 4 },
			{ key = ".ds-logs-web-default-2026.12.31-000002", doc_count = 3 },
			{ key = "partial-.ds-logs-web-default-2026.12.30-000001", doc_count = 2 },
			{ key = ".kibana", doc_count = 1 },
		}
		local data = { hits = { hits = {} }, aggregations = { indices = { buckets = buckets } } }
		answer = { content = { { type = "text", text = vim.json.encode(data) } } }
		local _, targets =
			call(providers.get("elasticsearch").targets, over_mcp, req({ range = { from = 1767000000000 } }))
		assert.are.equal("*", args.index)
		local iso = require("lens.core.logs.time").iso(1767000000000)
		assert.are.equal(iso, args.query_body.query.range["@timestamp"].gte)
		assert.are.same({
			{ name = "logs-app", description = "index" },
			{ name = "logs-web-default", description = "data stream" },
		}, targets)

		call(providers.get("elasticsearch").targets, over_mcp, req({ range = {} }))
		assert.is_not_nil(args.query_body.query.range["@timestamp"].gte)
		mcp.call = real_call
	end)

	it("calls OpenSearch APIs through the OpenSearch MCP server", function()
		local mcp = require("lens.providers.mcp")
		local real_call, args = mcp.call, nil
		mcp.call = function(_, name, input, on_done)
			assert.are.equal("GenericOpenSearchApiTool", name)
			args = input
			vim.schedule(function()
				local text = "OpenSearch API Response (POST /logs-*/_search):\n" .. vim.json.encode(es_hits(11, 30))
				on_done(nil, { content = { { type = "text", text = text } } })
			end)
			return function() end
		end
		local over_mcp = vim.tbl_extend("force", source, { type = "opensearch", transport = { type = "mcp" } })

		local err, res = search("opensearch", over_mcp)
		assert.is_nil(err)
		assert.are.equal(10, #res.records)
		assert.are.equal("POST", args.method)
		assert.are.equal("/logs-*/_search?ignore_unavailable=true", args.path)
		assert.are.equal(11, args.body.size)
		assert.are.same({ 1766999999990, 10 }, res.next)
		mcp.call = real_call
	end)

	it("lists fields and targets", function()
		serve(function(r)
			if r.url:find("_field_caps", 1, true) then
				return 200,
					{
						fields = {
							["service.name"] = { keyword = { aggregatable = true } },
							message = { text = {} },
							["message.keyword"] = { keyword = {} },
							_id = { _id = {} },
							service = { object = {} },
						},
					}
			end
			return 200,
				{
					indices = {
						{ name = "logs-app" },
						{ name = ".kibana" },
						{ name = ".ds-x", data_stream = "logs-x" },
					},
					aliases = { { name = "logs" } },
					data_streams = { { name = "logs-x" } },
				}
		end)
		local err, known = call(providers.get("elasticsearch").fields, source, req())
		assert.are.equal(nil, err)
		local names = vim.tbl_map(function(f)
			return f.name
		end, known)
		table.sort(names)
		assert.are.same({ "message", "service.name" }, names)
		local _, targets = call(providers.get("elasticsearch").targets, source, req())
		assert.are.same(
			{ "logs-x", "logs", "logs-app" },
			vim.tbl_map(function(x)
				return x.name
			end, targets)
		)
	end)

	it("counts logs per step", function()
		serve(function()
			local buckets = { { key = 1767000000000, doc_count = 3 }, { key = 1767000060000, doc_count = 5 } }
			return 200, { aggregations = { times = { buckets = buckets } } }
		end)
		local filters = { { field = "host", value = "a" } }
		local err, buckets = call(providers.get("elasticsearch").histogram, source, req({ filters = filters }), 60000)
		assert.is_nil(err)
		assert.are.same({ { time = 1767000000000, count = 3 }, { time = 1767000060000, count = 5 } }, buckets)
		local body = last().json
		assert.are.equal(0, body.size)
		assert.are.same({ field = "@timestamp", fixed_interval = "60000ms" }, body.aggs.times.date_histogram)
		assert.are.same({ { match_phrase = { host = "a" } } }, body.query.bool.filter)
	end)
end)
