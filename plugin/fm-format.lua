if vim.g.loaded_fm_format then
  return
end
vim.g.loaded_fm_format = true

vim.api.nvim_create_user_command("FmFormat", function()
  require("fm-format.formatter").format(0)
end, { desc = "Format FileMaker code" })
