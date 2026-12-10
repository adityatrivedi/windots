return {
  'nvim-lualine/lualine.nvim',
  cond = not vim.g.vscode,
  dependencies = { 'nvim-tree/nvim-web-devicons' },
  event = 'VeryLazy',
  config = function()
    local function update_wordcount(buf)
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      if vim.bo[buf].filetype ~= 'markdown' then
        vim.b[buf]._lualine_words = nil
        return
      end
      if buf == vim.api.nvim_get_current_buf() then
        vim.b[buf]._lualine_words = vim.fn.wordcount().words
      end
    end

    local function update_repo(buf)
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      local gs = vim.b[buf].gitsigns_status_dict
      if gs and gs.root and gs.root ~= '' then
        vim.b[buf]._lualine_repo = vim.fs.basename(gs.root)
        return
      end
      local root = vim.fs.root(buf, '.git')
      vim.b[buf]._lualine_repo = root and vim.fs.basename(root) or ''
    end

    local function get_repo()
      local gs = vim.b.gitsigns_status_dict
      if gs and gs.root and gs.root ~= '' then
        return vim.fs.basename(gs.root)
      end
      if vim.b._lualine_repo == nil then
        update_repo(vim.api.nvim_get_current_buf())
      end
      return vim.b._lualine_repo or ''
    end

    local group = vim.api.nvim_create_augroup('LualineCustom', { clear = true })

    vim.api.nvim_create_autocmd({ 'BufEnter', 'TextChanged', 'TextChangedI', 'FileType' }, {
      group = group,
      callback = function(ev)
        update_wordcount(ev.buf)
      end,
    })

    vim.api.nvim_create_autocmd({ 'BufEnter', 'DirChanged' }, {
      group = group,
      callback = function(ev)
        update_repo(ev.buf)
      end,
    })

    vim.api.nvim_create_autocmd('RecordingEnter', {
      group = group,
      callback = function()
        require('lualine').refresh({ place = { 'statusline' } })
      end,
    })

    vim.api.nvim_create_autocmd('RecordingLeave', {
      group = group,
      callback = function()
        vim.schedule(function()
          require('lualine').refresh({ place = { 'statusline' } })
        end)
      end,
    })

    -- Seed caches for the initial buffer (BufEnter may have fired before VeryLazy)
    local cur = vim.api.nvim_get_current_buf()
    update_wordcount(cur)
    update_repo(cur)

    require('lualine').setup({
      options = {
        theme = 'auto',
        icons_enabled = true,
        section_separators = { left = '', right = '' },
        component_separators = { left = '', right = '' },
        globalstatus = true,
      },
      sections = {
        lualine_a = {
          'mode',
          {
            function()
              return 'REC @' .. vim.fn.reg_recording()
            end,
            cond = function()
              return vim.fn.reg_recording() ~= ''
            end,
            color = { fg = '#1e2030', bg = '#f5a97f', gui = 'bold' },
          },
        },
        lualine_b = {
          {
            get_repo,
            cond = function()
              return get_repo() ~= ''
            end,
          },
          {
            'branch',
            fmt = function(str)
              if vim.fn.strchars(str) > 25 then
                return vim.fn.strcharpart(str, 0, 24) .. '…'
              end
              return str
            end,
          },
          {
            'diff',
            source = function()
              local gs = vim.b.gitsigns_status_dict
              if gs then
                return {
                  added = gs.added or 0,
                  modified = gs.changed or 0,
                  removed = gs.removed or 0,
                }
              end
            end,
          },
        },
        lualine_c = { { 'filename', path = 1 } },
        lualine_x = {
          'diagnostics',
          'searchcount',
          'selectioncount',
          {
            function()
              local words = vim.b._lualine_words
              if words == nil then
                words = vim.fn.wordcount().words
                vim.b._lualine_words = words
              end
              return words .. 'w'
            end,
            cond = function()
              return vim.bo.filetype == 'markdown'
            end,
          },
          {
            function()
              return 'SPELL'
            end,
            cond = function()
              return vim.wo.spell
            end,
          },
          {
            'encoding',
            cond = function()
              local enc = vim.bo.fileencoding
              return enc ~= '' and enc:lower() ~= 'utf-8'
            end,
          },
          {
            'fileformat',
            cond = function()
              return vim.bo.fileformat ~= 'unix'
            end,
          },
        },
        lualine_y = { 'filetype' },
        lualine_z = { 'location', 'progress' },
      },
      winbar = {
        lualine_c = { { 'filename', path = 1 } },
      },
      inactive_winbar = {
        lualine_c = { { 'filename', path = 1 } },
      },
    })
  end,
}

