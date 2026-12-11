local buf = vim.api.nvim_get_current_buf()

-- Compatibility shim: nvim-treesitter (master) registers `set-lang-from-info-string!`
-- assuming `match[id]` is a single TSNode, but Neovim 0.12 passes TSNode[].
if vim.fn.has('nvim-0.12') == 1 and not vim.g._md_info_string_directive_patched then
  vim.g._md_info_string_directive_patched = true
  local aliases = { ex = 'elixir', pl = 'perl', sh = 'bash', uxn = 'uxntal', ts = 'typescript' }
  vim.treesitter.query.add_directive('set-lang-from-info-string!', function(match, _, bufnr, pred, metadata)
    local node = match[pred[2]]
    if type(node) == 'table' then
      node = node[1]
    end
    if not node then
      return
    end
    local alias = vim.treesitter.get_node_text(node, bufnr):lower()
    metadata['injection.language'] = vim.filetype.match({ filename = 'a.' .. alias }) or aliases[alias] or alias
  end, { force = true })
end

-- Ensure Treesitter highlighting and folds work regardless of treesitter.lua branch
pcall(vim.treesitter.start, buf, 'markdown')

-- Treesitter heading folds open by default; spell off by default
vim.opt_local.foldmethod = 'expr'
vim.opt_local.foldexpr = 'v:lua.vim.treesitter.foldexpr()'
vim.opt_local.foldlevel = 99
vim.opt_local.spell = false

local function map(mode, lhs, rhs, opts)
  opts = vim.tbl_extend('force', { buffer = buf, silent = true }, opts or {})
  vim.keymap.set(mode, lhs, rhs, opts)
end

-- Telescope fuzzy heading outline (ATX headings, skipping fenced code blocks)
local function markdown_outline()
  local ok_pickers, pickers = pcall(require, 'telescope.pickers')
  if not ok_pickers then
    vim.notify('Telescope is not available', vim.log.levels.WARN)
    return
  end
  local finders = require('telescope.finders')
  local conf = require('telescope.config').values
  local actions = require('telescope.actions')
  local action_state = require('telescope.actions.state')
  local previewers = require('telescope.previewers')

  local src_buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(src_buf, 0, -1, false)
  local headings = {}
  local fence_char, fence_len = nil, 0

  for lnum, line in ipairs(lines) do
    if fence_char then
      local close = line:match('^%s*(' .. fence_char .. '+)%s*$')
      if close and #close >= fence_len then
        fence_char, fence_len = nil, 0
      end
    else
      local open_fence = line:match('^%s*(```+)') or line:match('^%s*(~~~+)')
      if open_fence then
        fence_char = open_fence:sub(1, 1)
        fence_len = #open_fence
      elseif line:match('^#+%s+') then
        table.insert(headings, {
          lnum = lnum,
          text = line,
        })
      end
    end
  end

  if #headings == 0 then
    vim.notify('No Markdown headings found', vim.log.levels.INFO)
    return
  end

  local ns = vim.api.nvim_create_namespace('markdown_outline_preview')

  pickers
    .new({}, {
      prompt_title = 'Markdown Headings',
      finder = finders.new_table({
        results = headings,
        entry_maker = function(entry)
          local display = string.format('%4d  %s', entry.lnum, entry.text)
          return {
            value = entry,
            display = display,
            ordinal = entry.text,
            lnum = entry.lnum,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      previewer = previewers.new_buffer_previewer({
        title = 'Heading Preview',
        define_preview = function(self, entry)
          local pbuf = self.state.bufnr
          local pwin = self.state.winid
          vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, lines)
          vim.bo[pbuf].filetype = 'markdown'
          pcall(vim.treesitter.start, pbuf, 'markdown')
          vim.api.nvim_buf_clear_namespace(pbuf, ns, 0, -1)
          vim.api.nvim_buf_set_extmark(pbuf, ns, entry.lnum - 1, 0, {
            line_hl_group = 'TelescopePreviewLine',
          })
          if pwin and vim.api.nvim_win_is_valid(pwin) then
            pcall(vim.api.nvim_win_set_cursor, pwin, { entry.lnum, 0 })
            vim.api.nvim_win_call(pwin, function()
              vim.cmd('normal! zz')
            end)
          end
        end,
      }),
      attach_mappings = function(prompt_bufnr)
        actions.select_default:replace(function()
          actions.close(prompt_bufnr)
          local selection = action_state.get_selected_entry()
          if selection then
            vim.api.nvim_win_set_cursor(0, { selection.lnum, 0 })
            vim.cmd('normal! zz')
          end
        end)
        return true
      end,
    })
    :find()
end

-- Smart list continuation for Insert <CR> and Normal o
local function is_empty_list_item(line)
  return line:match('^%s*[-*+]%s+%[[ xX%-]%]%s*$') ~= nil
    or line:match('^%s*%d+[.)]%s+%[[ xX%-]%]%s*$') ~= nil
    or line:match('^%s*[-*+]%s*$') ~= nil
    or line:match('^%s*%d+[.)]%s*$') ~= nil
end

map('i', '<CR>', function()
  local line = vim.api.nvim_get_current_line()
  if is_empty_list_item(line) then
    vim.api.nvim_set_current_line('')
    return
  end

  local col = vim.api.nvim_win_get_cursor(0)[2]
  if col >= #line then
    local ok, list = pcall(require, 'markdown.list')
    if ok and list.insert_list_item_below() then
      return
    end
  end

  local cr = vim.api.nvim_replace_termcodes('<CR>', true, false, true)
  vim.api.nvim_feedkeys(cr, 'n', false)
end, { desc = 'Smart Markdown list continuation' })

map('n', 'o', function()
  local ok, list = pcall(require, 'markdown.list')
  if ok and list.insert_list_item_below() then
    return
  end
  vim.api.nvim_feedkeys('o', 'n', false)
end, { desc = 'Open line with Markdown list continuation' })

-- Open Markdown image under cursor (or nearest image in buffer) on the client machine
local function open_markdown_image()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local cursor_row = vim.api.nvim_win_get_cursor(0)[1]
  local best_src, best_dist = nil, math.huge

  for lnum, line in ipairs(lines) do
    for target in line:gmatch('!%[[^%]]*%]%(([^)%s]+)') do
      local dist = math.abs(lnum - cursor_row)
      if dist < best_dist then
        best_src = target:gsub('^<', ''):gsub('>$', '')
        best_dist = dist
      end
    end
  end

  if not best_src then
    vim.notify('No Markdown image found in buffer', vim.log.levels.INFO)
    return
  end

  local resolved = best_src
  if not best_src:match('^https?://') then
    local buf_dir = vim.fs.dirname(vim.api.nvim_buf_get_name(buf))
    resolved = vim.fs.normalize(vim.fs.joinpath(buf_dir, best_src))
    if vim.fn.filereadable(resolved) ~= 1 then
      vim.notify('Image not found: ' .. resolved, vim.log.levels.WARN)
      return
    end
  end

  if vim.env.TERM_PROGRAM == 'rex' and vim.fn.executable('rex') == 1 then
    vim.system({ 'rex', 'open', resolved }, { detach = true })
    vim.notify('Opening via rex open: ' .. vim.fs.basename(resolved), vim.log.levels.INFO)
  else
    vim.ui.open(resolved)
    vim.notify('Opening image: ' .. vim.fs.basename(resolved), vim.log.levels.INFO)
  end
end

-- Buffer-local <leader>m* Markdown keymaps
if not vim.g.vscode then
  local mermaid = require('config.mermaid')
  mermaid.attach(buf)

  map('n', '<leader>mr', '<Cmd>RenderMarkdown toggle<CR>', { desc = 'Toggle RenderMarkdown' })
  map('n', '<leader>mz', '<Cmd>ZenMode<CR>', { desc = 'Toggle ZenMode' })
  map('n', '<leader>md', function()
    mermaid.open_float(buf)
  end, { desc = 'View Mermaid diagram (pannable)' })
  map('n', '<leader>mD', function()
    mermaid.toggle(buf)
  end, { desc = 'Toggle inline Mermaid diagrams' })
  map('n', '<leader>mI', open_markdown_image, { desc = 'Open image externally (rex open / OS viewer)' })
end

map('n', '<leader>mo', markdown_outline, { desc = 'Markdown heading outline' })
map('n', '<leader>mx', '<Cmd>MDTaskToggle<CR>', { desc = 'Toggle Markdown task' })
map('x', '<leader>mx', ':MDTaskToggle<CR>', { desc = 'Toggle Markdown tasks' })

map('n', '<leader>ms', function()
  vim.opt_local.spell = not vim.wo.spell
  vim.notify('Spell ' .. (vim.wo.spell and 'enabled' or 'disabled'), vim.log.levels.INFO)
end, { desc = 'Toggle Markdown spell check' })

map('n', '<leader>mt', '<Cmd>MDInsertToc<CR>', { desc = 'Insert Markdown TOC' })
map('x', '<leader>mt', ':MDInsertToc<CR>', { desc = 'Insert Markdown TOC' })

map('x', '<leader>mb', '<Esc>gv<Cmd>lua require("markdown.inline").toggle_emphasis_visual("b")<CR>', {
  desc = 'Markdown bold',
})

map('x', '<leader>mi', '<Esc>gv<Cmd>lua require("markdown.inline").toggle_emphasis_visual("i")<CR>', {
  desc = 'Markdown italic',
})

map('x', '<leader>mc', '<Esc>gv<Cmd>lua require("markdown.inline").toggle_emphasis_visual("c")<CR>', {
  desc = 'Markdown inline code',
})

map('x', '<leader>ml', '<Plug>(markdown_add_link_visual)', {
  remap = true,
  desc = 'Markdown add link',
})
