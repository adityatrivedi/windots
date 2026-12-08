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
  callback = function()
    vim.notify('File changed on disk. Buffer reloaded.', vim.log.levels.INFO)
  end,
})
