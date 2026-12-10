-- bootstrap lazy.nvim
local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'
if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({
    'git', 'clone', '--filter=blob:none',
    'https://github.com/folke/lazy.nvim.git',
    '--branch=stable', lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

-- leader key (must be set before lazy.nvim loads)
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- core options & autocmds
require('config.options')
require('config.autocmds')

-- plugins (auto-imported from lua/plugins/)
require('lazy').setup('plugins', {
  performance = {
    rtp = {
      disabled_plugins = {
        'gzip',
        'tarPlugin',
        'zipPlugin',
        'tutor',
      },
    },
  },
  change_detection = {
    notify = false,
  },
})

-- keymaps & LSP: VS Code vs standalone
if vim.g.vscode then
  require('config.vscode')
else
  require('config.keymaps')
  require('config.lsp')
end
