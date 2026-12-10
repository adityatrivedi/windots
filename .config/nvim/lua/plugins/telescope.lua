return {
  'nvim-telescope/telescope.nvim',
  version = '*',
  cond = not vim.g.vscode,
  cmd = 'Telescope',
  dependencies = {
    'nvim-lua/plenary.nvim',
  },
  opts = function()
    local actions = require('telescope.actions')
    return {
      defaults = {
        mappings = {
          n = {
            ['k'] = actions.move_selection_next,
            ['l'] = actions.move_selection_previous,
          },
        },
      },
    }
  end,
  keys = {
    { '<leader>ff', '<Cmd>Telescope find_files<CR>', desc = 'Find files' },
    { '<leader>fc', '<Cmd>Telescope git_status<CR>', desc = 'Changed files (git)' },
    {
      '<leader>fm',
      function()
        local builtin = require('telescope.builtin')
        if vim.fn.executable('rg') == 1 then
          builtin.find_files({
            prompt_title = 'Markdown Files',
            find_command = { 'rg', '--files', '--glob', '*.md' },
          })
        else
          builtin.find_files({
            prompt_title = 'Markdown Files',
            search_file = '.md',
          })
        end
      end,
      desc = 'Find Markdown files',
    },
    { '<leader>fg', '<Cmd>Telescope live_grep<CR>', desc = 'Live grep' },
    { '<leader>fb', '<Cmd>Telescope buffers<CR>', desc = 'Buffers' },
    { '<leader>fh', '<Cmd>Telescope help_tags<CR>', desc = 'Help tags' },
    { '<leader>fr', '<Cmd>Telescope oldfiles<CR>', desc = 'Recent files' },
    { '<leader>/', '<Cmd>Telescope current_buffer_fuzzy_find<CR>', desc = 'Search in buffer' },
  },
}
