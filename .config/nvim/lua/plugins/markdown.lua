return {
  {
    'MeanderingProgrammer/render-markdown.nvim',
    cond = not vim.g.vscode,
    ft = { 'markdown' },
    cmd = { 'RenderMarkdown' },
    dependencies = {
      'nvim-treesitter/nvim-treesitter',
      'nvim-tree/nvim-web-devicons',
    },
    opts = {
      render_modes = { 'n', 'c', 't' },
      anti_conceal = { enabled = false },
      win_options = {
        conceallevel = { default = 0, rendered = 3 },
        concealcursor = { default = '', rendered = 'nc' },
      },
      latex = { enabled = false },
      html = { enabled = false },
      yaml = { enabled = false },
    },
  },
  {
    'tadmccorkle/markdown.nvim',
    ft = { 'markdown' },
    opts = {
      mappings = {
        inline_surround_toggle = false,
        inline_surround_toggle_line = false,
        inline_surround_delete = false,
        inline_surround_change = false,
        link_add = false,
        link_follow = 'gx',
        go_curr_heading = false,
        go_parent_heading = false,
        go_next_heading = ']]',
        go_prev_heading = '[[',
      },
    },
    config = function(_, opts)
      -- Upstream markdown.nvim checks for `parser/markdown.so`, while Windows
      -- Neovim ships bundled parsers with `.dll`.
      if vim.fn.has('win32') == 1 then
        local orig = vim.api.nvim_get_runtime_file
        vim.api.nvim_get_runtime_file = function(name, all)
          local res = orig(name, all)
          if #res == 0 and name:match('^parser/.*%.so$') then
            return orig((name:gsub('%.so$', '.dll')), all)
          end
          return res
        end
        local ok, err = pcall(require('markdown').setup, opts)
        vim.api.nvim_get_runtime_file = orig
        if not ok then
          error(err)
        end
      else
        require('markdown').setup(opts)
      end
    end,
  },
  {
    'folke/zen-mode.nvim',
    cond = not vim.g.vscode,
    cmd = { 'ZenMode' },
    opts = {
      window = {
        width = 96,
        options = {
          number = false,
          relativenumber = false,
          signcolumn = 'no',
          cursorline = false,
        },
      },
      plugins = {
        options = {
          enabled = true,
          laststatus = 0,
        },
        twilight = { enabled = false },
      },
    },
  },
}
