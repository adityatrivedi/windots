-- Native Neovim 0.12 LSP setup (configs live in lsp/*.lua)
local mason_bin = vim.fs.joinpath(vim.fn.stdpath('data'), 'mason', 'bin')
local path_sep = vim.fn.has('win32') == 1 and ';' or ':'
local current_path = vim.env.PATH or ''
if not vim.tbl_contains(vim.split(current_path, path_sep, { plain = true }), mason_bin) then
  vim.env.PATH = mason_bin .. (current_path ~= '' and (path_sep .. current_path) or '')
end

vim.diagnostic.config({
  virtual_text = { spacing = 2, prefix = '●' },
  severity_sort = true,
})

local servers = {
  'marksman',
  'ruff',
  'jsonls',
  'yamlls',
  'taplo',
}

for _, name in ipairs(servers) do
  local cfg = vim.lsp.config[name]
  if cfg and type(cfg.cmd) == 'table' and cfg.cmd[1] and vim.fn.executable(cfg.cmd[1]) == 1 then
    vim.lsp.enable(name)
  end
end

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('UserLspKeymaps', { clear = true }),
  callback = function(ev)
    local function map(lhs, rhs, desc)
      vim.keymap.set('n', lhs, rhs, { buffer = ev.buf, silent = true, desc = desc })
    end

    map('gd', vim.lsp.buf.definition, 'Go to definition')
    map('grr', function()
      local ok, builtin = pcall(require, 'telescope.builtin')
      if ok then
        builtin.lsp_references()
      else
        vim.lsp.buf.references()
      end
    end, 'LSP references')
    map('<leader>ld', vim.diagnostic.open_float, 'Line diagnostics')
    map('<leader>la', vim.lsp.buf.code_action, 'Code action')
    map('<leader>lr', vim.lsp.buf.rename, 'Rename symbol')
  end,
})
