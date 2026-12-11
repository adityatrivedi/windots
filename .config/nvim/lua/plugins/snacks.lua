return {
  'folke/snacks.nvim',
  cond = not vim.g.vscode,
  priority = 900,
  lazy = false,
  init = function()
    -- Rex (Superlogical) renders with libghostty (full Kitty Graphics Protocol +
    -- Unicode placeholders) and streams PTY bytes over remote connections.
    -- Force Ghostty + remote direct-data transfer (t=d) so inline images stream
    -- to any connected Rex client without relying on local client file paths.
    if vim.env.TERM_PROGRAM == 'rex' then
      if not vim.env.SNACKS_GHOSTTY then
        vim.env.SNACKS_GHOSTTY = 'true'
      end
      if not vim.env.SNACKS_SSH then
        vim.env.SNACKS_SSH = 'true'
      end
    end
  end,
  opts = {
    image = {
      enabled = true,
      doc = {
        enabled = true,
        inline = true,
        float = true,
        max_width = 80,
        max_height = 40,
      },
      math = {
        enabled = false,
      },
      convert = {
        notify = false,
      },
    },
  },
  config = function(_, opts)
    require('snacks').setup(opts)
    -- Keep snacks.image focused on Markdown image links (markdown_inline/images.scm)
    -- so our fast Unicode mermaid.lua continues to own ```mermaid blocks without
    -- invoking mmdc.
    vim.treesitter.query.set('markdown', 'images', '')
  end,
}
