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

	it("parses JSON after a text prefix", function()
		local rec = parse.line('2025-12-28T15:51:44Z api | {"msg":"hello"}')
		assert.are.equal("hello", rec.fields.msg)
		assert.are.equal("2025-12-28T15:51:44Z", rec.fields.time)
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
		assert.are.equal("ERROR", rec.fields.level)
		assert.are.equal("2025-12-28T15:51:44Z", rec.fields.time)
		assert.are.equal(line, rec.fields.message)
		assert.are.equal("42", rec.fields.user)
	end)

	it("parses bracketed, Python, Go and klog levels", function()
		assert.are.equal("warn", parse.line("[2025-12-28 15:51:44] [warn] disk almost full").fields.level)
		local k = parse.line("E1228 15:51:44.123456    1234 server.go:42] listen failed")
		assert.are.equal("E", k.fields.level)
		assert.are.equal("server.go:42", k.fields.caller)
		assert.matches("15:51:44.123456$", k.fields.time)
		assert.are.equal(
			"I",
			parse.line("2025/12/28 15:51:44 ...cleanup.go:165:Cleanup() [I] Removed 0 runners").fields.level
		)
		assert.are.equal("INFO", parse.line("INFO:root:Starting server").fields.level)
	end)

	it("reads syslog and Apache times at the start of a line", function()
		assert.are.equal("Dec 28 15:51:44", parse.line("Dec 28 15:51:44 web sshd[123]: Failed password").fields.time)
		assert.are.equal(
			"28/Dec/2025:16:51:44 +0100",
			parse.line('[28/Dec/2025:16:51:44 +0100] "GET / HTTP/1.1" 200').fields.time
		)
	end)

	it("strips ANSI colors and docker timestamps", function()
		local rec = parse.line("2025-12-28T15:51:44.000000001Z \27[31mERROR\27[0m broken", { timestamps = true })
		assert.are.equal("ERROR", rec.fields.level)
		assert.are.equal("ERROR broken", rec.fields.message)
		assert.are.equal(1766937104000, rec.time)
	end)

	it("unwraps docker json-file lines", function()
		local rec =
			parse.line('{"log":"level=info msg=started port=80\\n","stream":"stdout","time":"2025-12-28T15:51:44Z"}')
		assert.are.equal("info", rec.fields.level)
		assert.are.equal("started", rec.fields.msg)
		assert.are.equal(nil, rec.fields.message)
		assert.are.equal("stdout", rec.fields.stream)
		local text = parse.line('{"log":"ERROR broken\\n","stream":"stderr","time":"2025-12-28T15:51:44Z"}')
		assert.are.equal("ERROR broken", text.fields.message)
	end)

	it("joins stack trace lines", function()
		local recs = parse.lines({
			"2025-12-28T15:51:44Z ERROR crash",
			"    at foo (bar.js:1)",
			"    at baz (qux.js:2)",
			"Caused by: java.io.IOException",
			"... 12 more",
			"2025-12-28T15:51:45Z INFO next",
		})
		assert.are.equal(2, #recs)
		assert.matches("qux.js:2", recs[1].fields.message)
		assert.matches("12 more", recs[1].fields.message)
	end)
end)
