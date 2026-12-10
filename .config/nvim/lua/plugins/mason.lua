return {
  'mason-org/mason.nvim',
  cond = not vim.g.vscode,
  cmd = { 'Mason', 'MasonInstall', 'MasonUpdate' },
  opts = {},
}
