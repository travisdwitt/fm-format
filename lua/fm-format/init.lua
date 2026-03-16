local M = {}

local formatter = require("fm-format.formatter")

function M.setup(opts)
  M.opts = opts or {}

  if M.opts.format_on_save then
    vim.api.nvim_create_autocmd("BufWritePre", {
      pattern = "*.fmfn",
      callback = function()
        M.format()
      end,
      group = vim.api.nvim_create_augroup("FmFormat", { clear = true }),
    })
  end
end

function M.format(opts)
  formatter.format(0, vim.tbl_deep_extend("force", M.opts or {}, opts or {}))
end

return M
