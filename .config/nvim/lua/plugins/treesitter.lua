return {
  'nvim-treesitter/nvim-treesitter',
  -- Pin to the classic, stable branch. The default `main` branch is the
  -- in-progress rewrite and drops the legacy `parsers.ft_to_lang` API that
  -- telescope.nvim (and many other plugins) still rely on.
  branch = 'master',
  build = ':TSUpdate',
  event = { 'BufReadPost', 'BufNewFile' },
  opts = {
    ensure_installed = {
      -- dotfiles / config languages
      'lua',
      'vim',
      'vimdoc',
      'query', -- treesitter query files
      'json',
      'toml',
      'yaml',
      'markdown',
      'markdown_inline',

      -- programming (edit to match your stack)
      'python',
      'javascript',
      'typescript',
      'tsx',
      'bash',
      'c_sharp',
      'powershell',
      'html',
      'css',

      -- misc
      'regex',
      'diff',
      'gitcommit',
      'gitignore',
    },
    highlight = {
      enable = true,
    },
    indent = {
      enable = true,
    },
    incremental_selection = {
      enable = true,
      keymaps = {
        init_selection = '<C-space>',
        node_incremental = '<C-space>',
        scope_incremental = false,
        node_decremental = '<BS>',
      },
    },
  },
  config = function(_, opts)
    -- Prefer zig on Windows, but fall back to standard C compilers on Linux/macOS/SSH.
    local compilers = { 'zig', 'clang', 'gcc', 'cc', 'cl' }
    require('nvim-treesitter.install').compilers = compilers

    -- Avoid spamming BufReadPost errors when no C compiler is installed on this host.
    local has_compiler = false
    for _, c in ipairs(compilers) do
      if vim.fn.executable(c) == 1 then
        has_compiler = true
        break
      end
    end
    if not has_compiler then
      opts = vim.tbl_extend('force', {}, opts, { ensure_installed = {} })
    end

    require('nvim-treesitter.configs').setup(opts)
  end,
}
