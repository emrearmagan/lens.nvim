if vim.g.loaded_lens then
	return
end
vim.g.loaded_lens = true

local highlights = require("lens.ui.highlights")
highlights.setup()
vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("LensHighlights", { clear = true }),
	callback = highlights.setup,
})
