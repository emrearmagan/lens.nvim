---@diagnostic disable: need-check-nil
local parse = require("lens.core.logs.parse")

describe("parse", function()
	it("parses JSON lines into their own fields", function()
		local line = '{"ts":1766937104,"level":"warn","msg":"slow","http":{"status":503}}'
		local rec = parse.line(line)
		assert.are.equal("warn", rec.fields.level)
		assert.are.equal("slow", rec.fields.msg)
		assert.are.equal(nil, rec.fields.message)
		assert.are.equal(503, rec.fields["http.status"])
		assert.are.same({ vim.NIL, "api" }, parse.line('{"tags":[null,"api"]}').fields.tags)
	end)

	it("keeps a message field the line brings", function()
		assert.are.equal("hi", parse.line('{"message":"hi"}').fields.message)
	end)

	it("parses logfmt", function()
		local rec = parse.line('time=2025-12-28T15:51:44Z level=error msg="db down" retry=3')
		assert.are.equal("error", rec.fields.level)
		assert.are.equal("db down", rec.fields.msg)
		assert.are.equal("3", rec.fields.retry)
	end)

	it("parses text lines with timestamp and level", function()
		local line = "2025-12-28T15:51:44Z ERROR worker-2 job failed after retry user=42"
		local rec = parse.line(line)
		assert.are.equal("error", rec.fields.level)
		assert.are.equal("2025-12-28T15:51:44Z", rec.fields.time)
		assert.are.equal(line, rec.fields.message)
		assert.are.equal("42", rec.fields.user)
	end)

	it("finds the level in the first words", function()
		assert.are.equal("warn", parse.line("[2025-12-28 15:51:44] [warning] disk almost full").fields.level)
		assert.are.equal("info", parse.line("2025-12-28 15:51:44.123 [main] INFO App - started").fields.level)
		assert.are.equal("warn", parse.line("2025-12-28T15:51:44Z WRN slow").fields.level)
		assert.is_nil(parse.line("2025-12-28T15:51:44Z connection error, retrying").fields.level)
	end)

	it("reads syslog lines and Apache and nginx access logs", function()
		assert.are.equal("Dec 28 15:51:44", parse.line("Dec 28 15:51:44 web sshd[123]: Failed password").fields.time)
		local access =
			parse.line('127.0.0.1 - - [28/Dec/2025:16:51:44 +0100] "GET /api HTTP/1.1" 503 12 "-" "curl/8.0"')
		assert.are.same({ "28/Dec/2025:16:51:44 +0100", "GET", "/api", 503, "curl/8.0" }, {
			access.fields.time,
			access.fields.method,
			access.fields.path,
			access.fields.status,
			access.fields.user_agent,
		})
	end)

	it("strips ANSI colors and docker timestamps", function()
		local rec = parse.line("2025-12-28T15:51:44.000000001Z \27[31mERROR\27[0m broken", { timestamps = true })
		assert.are.equal("error", rec.fields.level)
		assert.are.equal("ERROR broken", rec.fields.message)
		assert.are.equal(1766937104000, rec.time)
	end)

	it("joins stack trace lines", function()
		local recs = parse.lines({
			"2025-12-28T15:51:44Z ERROR crash",
			"    at foo (bar.js:1)",
			"    at baz (qux.js:2)",
			"2025-12-28T15:51:45Z INFO next",
		})
		assert.are.equal(2, #recs)
		assert.matches("qux.js:2", recs[1].fields.message)
	end)
end)
