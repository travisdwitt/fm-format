local M = {}

local formatter = require("fm-format.formatter")

function M.setup(opts)
  M.opts = opts or {}

  vim.api.nvim_create_user_command("FmFormat", function()
    formatter.format(0, M.opts)
  end, { desc = "Format FileMaker code" })

  if M.opts.format_on_save then
    vim.api.nvim_create_autocmd("BufWritePre", {
      pattern = "*.fmfn",
      callback = function()
        formatter.format(0, M.opts)
      end,
      group = vim.api.nvim_create_augroup("FmFormat", { clear = true }),
    })
  end
end

function M.format(opts)
  formatter.format(0, vim.tbl_deep_extend("force", M.opts or {}, opts or {}))
end

return M
