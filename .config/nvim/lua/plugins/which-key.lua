return {
  'folke/which-key.nvim',
  cond = not vim.g.vscode,
  event = 'VeryLazy',
  opts = {
    preset = 'modern',
    delay = 300,
    plugins = {
      marks = true,
      registers = true,
      spelling = { enabled = true, suggestions = 20 },
      presets = {
        operators = true,
        motions = true,
        text_objects = true,
        windows = true,
        nav = true,
        z = true,
        g = true,
      },
    },
    spec = {
      { '<leader>f', group = 'Find' },
      { '<leader>g', group = 'Git' },
      { '<leader>j', group = 'JSON (jq)' },
      { '<leader>l', group = 'LSP' },
      { '<leader>m', group = 'Markdown' },
      { '<leader>s', group = 'Splits / Windows' },
      { '<leader>y', group = 'Yank / Copy Ref' },
    },
  },
  keys = {
    {
      '<leader>?',
      function()
        require('which-key').show({ global = false })
      end,
      desc = 'Buffer keymaps (which-key)',
    },
    {
      '<leader>k',
      function()
        require('which-key').show({ global = true })
      end,
      desc = 'All keymaps (which-key)',
    },
  },
}
