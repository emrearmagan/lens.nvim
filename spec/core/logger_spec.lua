local logger = require("lens.core.logger")

describe("logger", function()
	if not vim.log.new then
		return pending("needs Neovim 0.13", function() end)
	end

	it("writes without secrets", function()
		logger.clear()
		logger.info("HTTP request", { status = 200 })
		logger.error("HTTP request failed", {
			url = "https://elastic:hunter2@es:9200/_search?api_key=abc",
			body = 'Authorization: Bearer xyz {"access_token":"t1"}',
		})

		local text = table.concat(vim.fn.readfile(vim.fs.joinpath(vim.fn.stdpath("log"), "lens.log")), "\n")
		assert.matches("[INFO] HTTP request | status=200", text, 1, true)
		assert.matches("[ERROR] HTTP request failed", text, 1, true)
		assert.matches("https://***@es:9200/_search?api_key=***", text, 1, true)
		for _, secret in ipairs({ "hunter2", "abc", "xyz", "t1" }) do
			assert.is_nil(text:find(secret, 1, true))
		end
	end)
end)
