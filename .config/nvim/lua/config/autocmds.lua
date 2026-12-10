-- Core autocmds
local auto_reload = vim.api.nvim_create_augroup('AutoReload', { clear = true })

vim.api.nvim_create_autocmd(
  { 'FocusGained', 'BufEnter', 'CursorHold', 'CursorHoldI', 'TermClose', 'TermLeave' },
  {
    group = auto_reload,
    callback = function()
      vim.schedule(function()
        if vim.fn.getcmdwintype() == '' and vim.bo.buftype == '' then
          vim.cmd('silent! checktime')
        end
      end)
    end,
  }
)

vim.api.nvim_create_autocmd('FileChangedShellPost', {
  group = auto_reload,
  callback = function(ev)
    vim.notify('File changed on disk. Buffer reloaded.', vim.log.levels.INFO)
    if vim.bo[ev.buf].filetype == 'markdown' and not vim.g.vscode then
      pcall(function()
        require('config.mermaid').render_buffer(ev.buf)
      end)
    end
  end,
})

vim.api.nvim_create_autocmd('TextYankPost', {
  group = vim.api.nvim_create_augroup('HighlightYank', { clear = true }),
  callback = function()
    vim.hl.on_yank({ timeout = 150 })
  end,
})

vim.api.nvim_create_autocmd('BufReadPost', {
  group = vim.api.nvim_create_augroup('RestoreCursor', { clear = true }),
  callback = function(ev)
    if vim.b[ev.buf]._cursor_restored then
      return
    end
    local exclude = { gitcommit = true, gitrebase = true }
    if vim.bo[ev.buf].buftype ~= '' or exclude[vim.bo[ev.buf].filetype] then
      return
    end
    vim.b[ev.buf]._cursor_restored = true

    local mark = vim.api.nvim_buf_get_mark(ev.buf, '"')
    local line_count = vim.api.nvim_buf_line_count(ev.buf)
    if mark[1] <= 0 or line_count <= 0 then
      return
    end

    local row = math.max(1, math.min(mark[1], line_count))
    local line = vim.api.nvim_buf_get_lines(ev.buf, row - 1, row, false)[1] or ''
    local col = math.max(0, math.min(mark[2], math.max(0, #line - 1)))
    local win = vim.fn.bufwinid(ev.buf)
    if win ~= -1 then
      pcall(vim.api.nvim_win_set_cursor, win, { row, col })
    end
  end,
})

vim.api.nvim_create_autocmd('VimResized', {
  group = vim.api.nvim_create_augroup('EqualizeSplits', { clear = true }),
  callback = function()
    local current_tab = vim.fn.tabpagenr()
    vim.cmd('tabdo wincmd =')
    vim.cmd('tabnext ' .. current_tab)
  end,
})

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('ConfigFolding', { clear = true }),
  pattern = { 'json', 'jsonc', 'yaml', 'toml' },
  callback = function(ev)
    pcall(vim.treesitter.start, ev.buf)
    local win = vim.fn.bufwinid(ev.buf)
    if win ~= -1 then
      vim.wo[win][0].foldmethod = 'expr'
      vim.wo[win][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
      vim.wo[win][0].foldlevel = 99
    end
  end,
})
