return {
  'lewis6991/gitsigns.nvim',
  cond = not vim.g.vscode,
  event = { 'BufReadPre', 'BufNewFile' },
  opts = {
    on_attach = function(bufnr)
      local gs = require('gitsigns')
      local function map(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
      end

      map('n', ']h', function()
        if vim.wo.diff then
          vim.cmd.normal({ ']c', bang = true })
        else
          gs.nav_hunk('next')
        end
      end, 'Next git hunk')

      map('n', '[h', function()
        if vim.wo.diff then
          vim.cmd.normal({ '[c', bang = true })
        else
          gs.nav_hunk('prev')
        end
      end, 'Previous git hunk')

      map('n', '<leader>gp', gs.preview_hunk, 'Preview hunk')
      map('n', '<leader>gs', gs.stage_hunk, 'Stage hunk')
      map('x', '<leader>gs', function()
        gs.stage_hunk({ vim.fn.line('.'), vim.fn.line('v') })
      end, 'Stage hunk')
      map('n', '<leader>gr', gs.reset_hunk, 'Reset hunk')
      map('x', '<leader>gr', function()
        gs.reset_hunk({ vim.fn.line('.'), vim.fn.line('v') })
      end, 'Reset hunk')
      map('n', '<leader>gS', gs.stage_buffer, 'Stage buffer')
      map('n', '<leader>gb', function()
        gs.blame_line({ full = true })
      end, 'Blame line')
    end,
  },
}
