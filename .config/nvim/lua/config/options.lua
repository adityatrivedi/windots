-- Core, safe editor options
local o = vim.opt

-- UI
o.number = true
o.relativenumber = true
o.signcolumn = 'yes'
o.cursorline = true
o.termguicolors = true
o.showmode = false
o.fillchars = { eob = ' ' }

-- Wrapping
o.wrap = true
o.linebreak = true
o.breakindent = true

-- Scrolling
o.scrolloff = 8
o.sidescrolloff = 8

-- Tabs/indent
o.expandtab = true
o.shiftwidth = 2
o.tabstop = 2
o.smartindent = true

-- Search
o.ignorecase = true
o.smartcase = true
o.incsearch = true
o.hlsearch = true
o.inccommand = 'split'

-- File handling
o.autoread = true
o.fileformats = 'unix,dos'
o.foldlevelstart = 99
o.undofile = true
o.swapfile = false
o.backup = false
o.hidden = true

-- Disable built-in markdown ftplugin mappings so markdown.nvim owns them
vim.g.no_markdown_maps = 1

-- Backspace
o.backspace = 'indent,eol,start' -- Allow backspace on indent, EOL, or insert mode start position

-- Behavior
o.updatetime = 300
o.timeoutlen = 400
o.splitright = true
o.splitbelow = true
o.mouse = 'a'
o.clipboard = 'unnamedplus'
o.completeopt = { 'menu', 'menuone', 'noselect' }

-- Copy-only OSC 52 clipboard over SSH (avoids paste hangs in Windows Terminal).
-- Rex shells are spawned by its server, not sshd, so SSH_* is never set there.
if vim.env.SSH_TTY or vim.env.SSH_CONNECTION or vim.env.TERM_PROGRAM == 'rex' then
  local osc52 = require('vim.ui.clipboard.osc52')
  local cache = {}
  local function copy(reg)
    local fn = osc52.copy(reg)
    return function(lines, regtype)
      cache[reg] = { lines, regtype }
      fn(lines, regtype)
    end
  end
  local function paste(reg)
    return function()
      return cache[reg] or { {}, 'v' }
    end
  end
  vim.g.clipboard = {
    name = 'osc52-copy',
    copy = { ['+'] = copy('+'), ['*'] = copy('*') },
    paste = { ['+'] = paste('+'), ['*'] = paste('*') },
  }
end
