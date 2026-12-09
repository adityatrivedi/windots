-- VS Code Neovim keymaps
local map = vim.keymap.set
map('', '<Space>', '<Nop>')

-- Replace hjkl navigation with j k l ;
-- Map: j->left, k->down, l->up, ;->right across normal/visual/operator-pending
map({ 'n', 'x', 'o' }, 'j', 'h', { desc = 'Left' })
map({ 'n', 'x', 'o' }, 'k', 'j', { desc = 'Down' })
map({ 'n', 'x', 'o' }, 'l', 'k', { desc = 'Up' })
map({ 'n', 'x', 'o' }, ';', 'l', { desc = 'Right' })
map({ 'n', 'x', 'o' }, "'", ';', { desc = 'Repeat previous movement' })

map('n', '<leader>h', '<Cmd>nohlsearch<CR>', { silent = true, desc = 'Clear search' })
