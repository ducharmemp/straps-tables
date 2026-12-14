if vim.g.loaded_straps_tables then
  return
end
vim.g.loaded_straps_tables = true

local function register()
  require("straps_tables").register()
end

register()
local group = vim.api.nvim_create_augroup("straps_tables", { clear = true })
vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = register })
