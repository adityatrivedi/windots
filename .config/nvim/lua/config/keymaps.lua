-- Standalone Neovim keymaps
local map = vim.keymap.set
vim.keymap.set("", "<Space>", "<Nop>")

-- Replace hjkl navigation with j k l ;
-- Map: j->left, k->down, l->up, ;->right across normal/visual/operator-pending
map({ 'n', 'x', 'o' }, 'j', 'h', { desc = 'Left' })
map({ 'n', 'x' }, 'k', function()
  return vim.v.count == 0 and 'gj' or 'j'
end, { expr = true, desc = 'Down (display line)' })
map({ 'n', 'x' }, 'l', function()
  return vim.v.count == 0 and 'gk' or 'k'
end, { expr = true, desc = 'Up (display line)' })
map('o', 'k', 'j', { desc = 'Down' })
map('o', 'l', 'k', { desc = 'Up' })
map({ 'n', 'x', 'o' }, ';', 'l', { desc = 'Right' })
map({ 'n', 'x', 'o' }, "'", ';', { desc = 'Repeat previous movement' })

-- Common actions
map('n', '<leader>w', '<Cmd>write<CR>', { silent = true, desc = 'Write' })
map('n', '<leader>q', '<Cmd>quit<CR>',  { silent = true, desc = 'Quit' })

map('n', '<leader>h', '<Cmd>nohlsearch<CR>', { silent = true, desc = 'Clear search' })

-- Clipboard & visual ergonomics
map('x', 'p', 'P', { silent = true, desc = 'Paste without overwriting register' })
map('x', '<', '<gv', { silent = true, desc = 'Indent left and reselect' })
map('x', '>', '>gv', { silent = true, desc = 'Indent right and reselect' })

-- Copilot reference copy helpers (<leader>y*)
local function current_relpath()
  local path = vim.api.nvim_buf_get_name(0)
  if path == '' then
    vim.notify('Buffer has no file path', vim.log.levels.WARN)
    return nil
  end
  local norm_path = vim.fs.normalize(path)
  local root = vim.fs.root(0, '.git') or vim.uv.cwd()
  if root then
    local rel = vim.fs.relpath(vim.fs.normalize(root), norm_path)
    if rel and rel ~= '' then
      return (rel:gsub('\\', '/'))
    end
  end
  return (vim.fn.fnamemodify(path, ':~:.'):gsub('\\', '/'))
end

local function visual_line_range()
  local l1 = vim.fn.line('v')
  local l2 = vim.fn.line('.')
  return math.min(l1, l2), math.max(l1, l2)
end

local function exit_visual()
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)
  vim.api.nvim_feedkeys(esc, 'nx', false)
end

map('n', '<leader>yl', function()
  local rel = current_relpath()
  if not rel then
    return
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local ref = string.format('%s:%d', rel, line)
  vim.fn.setreg('+', ref)
  vim.notify('Copied: ' .. ref, vim.log.levels.INFO)
end, { silent = true, desc = 'Copy relative path:line' })

map('x', '<leader>yl', function()
  local rel = current_relpath()
  if not rel then
    exit_visual()
    return
  end
  local start_line, end_line = visual_line_range()
  local ref = start_line == end_line
    and string.format('%s:%d', rel, start_line)
    or string.format('%s:%d-%d', rel, start_line, end_line)
  vim.fn.setreg('+', ref)
  exit_visual()
  vim.notify('Copied: ' .. ref, vim.log.levels.INFO)
end, { silent = true, desc = 'Copy relative path:start-end' })

map('x', '<leader>yc', function()
  local rel = current_relpath()
  if not rel then
    exit_visual()
    return
  end
  local start_line, end_line = visual_line_range()
  local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
  local max_ticks = 0
  for _, line in ipairs(lines) do
    for ticks in line:gmatch('`+') do
      if #ticks > max_ticks then
        max_ticks = #ticks
      end
    end
  end
  local fence = string.rep('`', math.max(3, max_ticks + 1))
  local ft = vim.bo.filetype or ''
  local header = start_line == end_line
    and string.format('%s:%d', rel, start_line)
    or string.format('%s:%d-%d', rel, start_line, end_line)
  local payload = string.format('%s\n%s%s\n%s\n%s', header, fence, ft, table.concat(lines, '\n'), fence)
  vim.fn.setreg('+', payload)
  exit_visual()
  vim.notify(string.format('Copied snippet: %s (%d lines)', header, #lines), vim.log.levels.INFO)
end, { silent = true, desc = 'Copy fenced snippet with path:range' })

-- Window management (<leader>s prefix: "s" for split)
-- Navigation mirrors the j/k/l/; movement layout above
map('n', '<leader>sj', '<C-w>h', { silent = true, desc = 'Focus window left' })
map('n', '<leader>sk', '<C-w>j', { silent = true, desc = 'Focus window down' })
map('n', '<leader>sl', '<C-w>k', { silent = true, desc = 'Focus window up' })
map('n', '<leader>s;', '<C-w>l', { silent = true, desc = 'Focus window right' })

map('n', '<leader>sv', '<Cmd>vsplit<CR>', { silent = true, desc = 'Split vertical' })
map('n', '<leader>sh', '<Cmd>split<CR>',  { silent = true, desc = 'Split horizontal' })
map('n', '<leader>sx', '<Cmd>close<CR>',  { silent = true, desc = 'Close window' })
map('n', '<leader>so', '<Cmd>only<CR>',   { silent = true, desc = 'Close other windows' })
map('n', '<leader>se', '<C-w>=',          { silent = true, desc = 'Equalize windows' })

-- Resize focused window
map('n', '<C-Up>',    '<Cmd>resize +2<CR>',          { silent = true, desc = 'Increase window height' })
map('n', '<C-Down>',  '<Cmd>resize -2<CR>',          { silent = true, desc = 'Decrease window height' })
map('n', '<C-Left>',  '<Cmd>vertical resize -2<CR>', { silent = true, desc = 'Decrease window width' })
map('n', '<C-Right>', '<Cmd>vertical resize +2<CR>', { silent = true, desc = 'Increase window width' })
