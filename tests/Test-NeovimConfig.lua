-- End-to-end Neovim config verification script.
-- Run via: nvim --headless -l tests/Test-NeovimConfig.lua
-- Or inside an active config session: nvim --headless "+luafile tests/Test-NeovimConfig.lua" +qa
-- Mode via env WINDOTS_NVIM_TEST_MODE: "standalone" (default), "vscode", or "ssh".

local failures = {}

local function check(cond, msg)
  if not cond then
    table.insert(failures, msg)
  end
end

local function repo_root()
  local env_root = vim.env.WINDOTS_REPO_ROOT
  if env_root and env_root ~= '' then
    return vim.fs.normalize(env_root)
  end
  return vim.fs.normalize(vim.uv.cwd())
end

local function has_keymap(mode, lhs, buf)
  local maps = buf and vim.api.nvim_buf_get_keymap(buf, mode) or vim.api.nvim_get_keymap(mode)
  local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
  for _, m in ipairs(maps) do
    if vim.api.nvim_replace_termcodes(m.lhs, true, true, true) == target then
      return true
    end
  end
  return false
end

local function collect_lua_files(dir, acc)
  for name, kind in vim.fs.dir(dir) do
    local full = vim.fs.joinpath(dir, name)
    if kind == 'directory' then
      collect_lua_files(full, acc)
    elseif kind == 'file' and name:sub(-4) == '.lua' then
      table.insert(acc, full)
    end
  end
end

local mode = vim.env.WINDOTS_NVIM_TEST_MODE or 'standalone'
local root = repo_root()
local nvim_dir = vim.fs.joinpath(root, '.config', 'nvim')

check(vim.v.errmsg == '', 'startup v:errmsg not empty: ' .. tostring(vim.v.errmsg))

if mode == 'vscode' then
  check(vim.g.vscode == 1, 'expected g:vscode == 1 in vscode mode')

  local ok_lazy, lazy_cfg = pcall(require, 'lazy.core.config')
  check(ok_lazy, 'failed to load lazy.core.config')
  if ok_lazy then
    local forbidden = {
      'catppuccin',
      'lualine.nvim',
      'telescope.nvim',
      'gitsigns.nvim',
      'diffview.nvim',
      'mason.nvim',
      'which-key.nvim',
      'render-markdown.nvim',
      'zen-mode.nvim',
      'snacks.nvim',
    }
    for _, name in ipairs(forbidden) do
      local p = lazy_cfg.plugins[name]
      local loaded = p and p._ and p._.loaded ~= nil
      check(not loaded, 'plugin should not load in vscode mode: ' .. name)
    end
  end

  for _, key in ipairs({ 'j', 'k', 'l', ';' }) do
    check(has_keymap('n', key), 'missing vscode navigation map: ' .. key)
  end
elseif mode == 'ssh' then
  check(type(vim.g.clipboard) == 'table', 'expected table vim.g.clipboard over SSH')
  if type(vim.g.clipboard) == 'table' then
    check(vim.g.clipboard.name == 'osc52-copy', 'expected osc52-copy clipboard, got: ' .. tostring(vim.g.clipboard.name))
    local paste_fn = vim.g.clipboard.paste and vim.g.clipboard.paste['+']
    check(type(paste_fn) == 'function', 'expected paste function on osc52-copy')
    if type(paste_fn) == 'function' then
      local ok_paste, res = pcall(paste_fn)
      check(ok_paste and type(res) == 'table', 'osc52-copy paste fallback failed')
    end
  end
  -- Exercise <leader>yl through the copy-only OSC 52 provider (works on headless Linux too)
  local readme = vim.fs.joinpath(root, 'README.md')
  vim.cmd('edit ' .. vim.fn.fnameescape(readme))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<leader>yl', true, true, true), 'mx', false)
  local copied = vim.fn.getreg('+')
  check(copied == 'README.md:1', 'expected <leader>yl over SSH to copy README.md:1, got: ' .. tostring(copied))
else
  -- 1. Syntax-check every Lua file under .config/nvim
  local lua_files = {}
  collect_lua_files(nvim_dir, lua_files)
  check(#lua_files >= 15, 'expected at least 15 Lua files under .config/nvim, found ' .. #lua_files)
  for _, path in ipairs(lua_files) do
    local chunk, err = loadfile(path)
    check(chunk ~= nil, 'Lua syntax error in ' .. path .. ': ' .. tostring(err))
  end

  -- 2. Verify all expected plugins are registered and installed
  local ok_lazy, lazy_cfg = pcall(require, 'lazy.core.config')
  check(ok_lazy, 'failed to load lazy.core.config')
  if ok_lazy then
    local expected_plugins = {
      'catppuccin',
      'lualine.nvim',
      'telescope.nvim',
      'nvim-treesitter',
      'which-key.nvim',
      'render-markdown.nvim',
      'markdown.nvim',
      'zen-mode.nvim',
      'gitsigns.nvim',
      'diffview.nvim',
      'mason.nvim',
      'snacks.nvim',
    }
    for _, name in ipairs(expected_plugins) do
      local p = lazy_cfg.plugins[name]
      check(p ~= nil, 'missing plugin spec: ' .. name)
      if p then
        check(p._.installed == true, 'plugin not installed: ' .. name)
      end
    end
  end

  -- 3. Load VeryLazy plugins (UIEnter does not fire in --headless) and check core options/keymaps
  local ok_vl, vl_err = pcall(function()
    require('lazy').load({ plugins = { 'lualine.nvim', 'which-key.nvim' } })
  end)
  check(ok_vl, 'failed to load VeryLazy plugins: ' .. tostring(vl_err))

  check(vim.o.fileformats == 'unix,dos', 'expected fileformats=unix,dos, got ' .. tostring(vim.o.fileformats))
  check(vim.o.foldlevelstart == 99, 'expected foldlevelstart=99, got ' .. tostring(vim.o.foldlevelstart))
  check(vim.o.laststatus == 3, 'expected laststatus=3 (globalstatus), got ' .. tostring(vim.o.laststatus))

  for _, key in ipairs({
    'j',
    'k',
    'l',
    ';',
    '<leader>yl',
    '<leader>fc',
    '<leader>fm',
    '<leader>gd',
    '<leader>gD',
    '<leader>?',
    '<leader>k',
  }) do
    check(has_keymap('n', key), 'missing normal keymap: ' .. key)
  end
  check(has_keymap('x', '<leader>yl'), 'missing visual keymap: <leader>yl')
  check(has_keymap('x', '<leader>yc'), 'missing visual keymap: <leader>yc')

  -- 4. Native 0.12 LSP server specs
  for _, name in ipairs({ 'marksman', 'ruff', 'jsonls', 'yamlls', 'taplo' }) do
    local cfg = vim.lsp.config[name]
    check(type(cfg) == 'table', 'missing vim.lsp.config entry: ' .. name)
    if type(cfg) == 'table' then
      check(type(cfg.cmd) == 'table' and type(cfg.cmd[1]) == 'string', 'invalid cmd for LSP: ' .. name)
      check(type(cfg.filetypes) == 'table' and #cfg.filetypes > 0, 'invalid filetypes for LSP: ' .. name)
      check(type(cfg.root_markers) == 'table' and #cfg.root_markers > 0, 'invalid root_markers for LSP: ' .. name)
    end
  end

  -- 5. Markdown buffer: ftplugin, plugins, and <leader>yl reference copy
  local readme = vim.fs.joinpath(root, 'README.md')
  vim.cmd('edit ' .. vim.fn.fnameescape(readme))
  local md_buf = vim.api.nvim_get_current_buf()
  check(vim.bo[md_buf].filetype == 'markdown', 'expected markdown filetype on README.md')
  for _, key in ipairs({ '<leader>mo', '<leader>md', '<leader>mD', '<leader>mI', '<leader>mr', '<leader>mz' }) do
    check(has_keymap('n', key, md_buf), 'missing markdown buffer keymap: ' .. key)
  end
  if vim.fn.has('clipboard') == 1 then
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<leader>yl', true, true, true), 'mx', false)
    local copied = vim.fn.getreg('+')
    check(copied == 'README.md:1', 'expected <leader>yl to copy README.md:1, got: ' .. tostring(copied))
  end

  -- 6. JSON buffer: window-local folding must not leak to :new, and jq keymaps attach when jq is on PATH
  local lockfile = vim.fs.joinpath(nvim_dir, 'lazy-lock.json')
  vim.cmd('edit ' .. vim.fn.fnameescape(lockfile))
  local json_buf = vim.api.nvim_get_current_buf()
  check(vim.wo.foldmethod == 'expr', 'expected foldmethod=expr on JSON buffer, got ' .. tostring(vim.wo.foldmethod))
  if vim.fn.executable('jq') == 1 then
    check(vim.bo[json_buf].formatprg == 'jq .', 'expected formatprg=jq . on JSON buffer')
    for _, key in ipairs({ '<leader>jf', '<leader>js', '<leader>jc' }) do
      check(has_keymap('n', key, json_buf), 'missing JSON jq keymap: ' .. key)
    end
  end
  vim.cmd('new')
  check(vim.wo.foldmethod == 'manual', 'ConfigFolding leaked to :new split: ' .. tostring(vim.wo.foldmethod))
  check(vim.go.foldmethod == 'manual', 'ConfigFolding leaked to global foldmethod: ' .. tostring(vim.go.foldmethod))
  vim.cmd('close')

  -- 7. Diffview loads cleanly with j/k/l/; panel navigation
  local ok_dv, dv_cfg = pcall(function()
    require('lazy').load({ plugins = { 'diffview.nvim' } })
    return require('diffview.config').get_config()
  end)
  check(ok_dv and type(dv_cfg) == 'table', 'failed to load diffview.nvim')
  if ok_dv and type(dv_cfg) == 'table' then
    local fp = dv_cfg.keymaps and dv_cfg.keymaps.file_panel or {}
    local found = {}
    for _, entry in ipairs(fp) do
      if type(entry) == 'table' and entry[1] == 'n' and entry[2] then
        found[entry[2]] = true
      end
    end
    for _, key in ipairs({ 'j', 'k', 'l', ';' }) do
      check(found[key] == true, 'missing diffview file_panel mapping: ' .. key)
    end
  end

  check(vim.v.errmsg == '', 'runtime v:errmsg not empty: ' .. tostring(vim.v.errmsg))
end

if #failures > 0 then
  io.stderr:write('Neovim config test FAILED (' .. mode .. '):\n')
  for _, msg in ipairs(failures) do
    io.stderr:write('  - ' .. msg .. '\n')
  end
  vim.cmd('cquit 1')
else
  io.stdout:write('Neovim config test PASSED (' .. mode .. ')\n')
end
