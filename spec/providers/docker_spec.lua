---@diagnostic disable: need-check-nil
local providers = require("lens.providers")
local support = require("spec.support.providers")

local call, search = support.call, support.search

describe("docker", function()
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p")

	it("reads docker logs or a file inside the container", function()
		local fake = dir .. "/docker"
		vim.fn.writefile({
			"#!/bin/sh",
			'if [ "$1" = "ps" ]; then echo \'{"Names":"api","Image":"api:1","Status":"Up","Labels":"com.docker.compose.project=shop"}\'; exit 0; fi',
			'echo "$@" > ' .. dir .. "/args",
			"echo '2025-12-28T10:00:00.000000001Z INFO hello'",
			"echo '2025-12-28T10:00:02.000000001Z ERROR bad' >&2",
		}, fake)
		vim.fn.setfperm(fake, "rwxr-xr-x")
		local path = vim.env.PATH
		vim.env.PATH = dir .. ":" .. path
		local source = { name = "d", type = "docker", container = "api" }
		local err, res = search("docker", source)
		assert.are.equal(nil, err)
		assert.are.equal(2, #res.records)
		assert.are.equal("stderr", res.records[1].fields.stream)
		assert.are.equal("ERROR", res.records[1].fields.level)
		local _, targets = call(providers.get("docker").targets, source, support.req())
		assert.are.equal("api", targets[1].name)
		assert.are.equal("api:1, Up", targets[1].description)
		search("docker", source, { range = { from = 1000, to = 2500 } })
		assert.are.equal("logs --timestamps --tail 5000 --since 1 --until 3 api", vim.fn.readfile(dir .. "/args")[1])
		search("docker", { name = "d3", type = "docker", container = "api", path = "/var/log/app.log" })
		assert.are.equal("exec api tail -n 5000 /var/log/app.log", vim.fn.readfile(dir .. "/args")[1])
		local nerr = search("docker", { name = "d2", type = "docker" })
		vim.env.PATH = path
		assert.matches("No container selected", nerr)
	end)
end)
