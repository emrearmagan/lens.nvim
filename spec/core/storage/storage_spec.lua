local storage = require("lens.core.storage")

describe("storage", function()
	local data_home = vim.env.XDG_DATA_HOME

	before_each(function()
		vim.env.XDG_DATA_HOME = vim.fn.tempname()
	end)

	after_each(function()
		vim.env.XDG_DATA_HOME = data_home
	end)

	it("saves and reads values", function()
		assert.are.equal(nil, storage.read("test.json"))
		storage.write("test.json", { { query = "level: error" } })
		assert.are.same({ { query = "level: error" } }, storage.read("test.json"))
		assert.are.equal(1, vim.fn.filereadable(vim.env.XDG_DATA_HOME .. "/nvim/lens/test.json"))
	end)

	it("writes files only you can read", function()
		storage.write("test.json", { 1 })
		local stat = assert(vim.uv.fs_stat(vim.env.XDG_DATA_HOME .. "/nvim/lens/test.json"))
		assert.are.equal("600", string.format("%o", stat.mode % 512))
	end)

	it("clears everything", function()
		storage.write("test.json", { 1 })
		storage.clear()
		assert.are.equal(nil, storage.read("test.json"))
	end)
end)
