local function resolve_default_branch()
  local cwd = vim.fs.root(0, '.git') or vim.uv.cwd()
  local sym = vim.system(
    { 'git', 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD' },
    { cwd = cwd, text = true }
  ):wait()
  if sym.code == 0 and sym.stdout then
    local ref = vim.trim(sym.stdout)
    if ref ~= '' then
      return ref
    end
  end

  for _, candidate in ipairs({ 'origin/main', 'main', 'origin/master', 'master' }) do
    local res = vim.system(
      { 'git', 'rev-parse', '--verify', '--quiet', candidate },
      { cwd = cwd, text = true }
    ):wait()
    if res.code == 0 then
      return candidate
    end
  end

  return 'HEAD~1'
end

return {
  'dlyongemallo/diffview.nvim',
  cond = not vim.g.vscode,
  cmd = { 'DiffviewOpen', 'DiffviewClose', 'DiffviewFileHistory' },
  keys = {
    { '<leader>gd', '<Cmd>DiffviewOpen<CR>', desc = 'Diff working tree' },
    {
      '<leader>gD',
      function()
        local base = resolve_default_branch()
        vim.cmd('DiffviewOpen ' .. base .. '...HEAD')
      end,
      desc = 'Diff against default branch',
    },
    { '<leader>gh', '<Cmd>DiffviewFileHistory %<CR>', desc = 'File history' },
    { '<leader>gx', '<Cmd>DiffviewClose<CR>', desc = 'Close Diffview' },
  },
  opts = function()
    local actions = require('diffview.actions')
    local panel_nav = {
      { 'n', 'j', actions.close_fold, { desc = 'Collapse fold' } },
      { 'n', 'k', actions.next_entry, { desc = 'Next entry' } },
      { 'n', 'l', actions.prev_entry, { desc = 'Previous entry' } },
      { 'n', ';', actions.select_entry, { desc = 'Select entry' } },
    }
    return {
      keymaps = {
        file_panel = panel_nav,
        file_history_panel = panel_nav,
      },
    }
  end,
}
