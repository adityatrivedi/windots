local M = {}

local ns = vim.api.nvim_create_namespace('markdown_mermaid')
local CACHE_MAX = 100
local cache = {}
local cache_order = {}
local inflight = {}
local warned_missing = false

local package_spec = 'beautiful-mermaid@1.1.3'
local renderer_dir = vim.fs.joinpath(vim.fn.stdpath('data'), 'mermaid-renderer')
local render_script = vim.fs.joinpath(renderer_dir, 'render.mjs')
local pkg_dir = vim.fs.joinpath(renderer_dir, 'node_modules', 'beautiful-mermaid')

local render_script_src = [[
import { renderMermaidASCII } from 'beautiful-mermaid';

const opts = {
  useAscii: false,
  paddingX: 2,
  paddingY: 1,
  boxBorderPadding: 0,
  colorMode: 'none',
};

const chunks = [];
for await (const chunk of process.stdin) chunks.push(chunk);
const raw = Buffer.concat(chunks).toString('utf8');

if (process.argv.includes('--batch')) {
  const sources = JSON.parse(raw);
  const results = sources.map((src) => {
    try {
      return { out: renderMermaidASCII(src, opts) };
    } catch (err) {
      return { err: err && err.message ? String(err.message) : String(err) };
    }
  });
  process.stdout.write(JSON.stringify(results));
} else {
  const out = renderMermaidASCII(raw, opts);
  process.stdout.write(out);
}
]]

local function is_installed()
  return vim.uv.fs_stat(pkg_dir) ~= nil
end

local function ensure_render_script()
  local existing
  local rfd = io.open(render_script, 'rb')
  if rfd then
    existing = rfd:read('*a')
    rfd:close()
  end
  if existing == render_script_src then
    return
  end
  vim.fn.mkdir(renderer_dir, 'p')
  local fd = assert(io.open(render_script, 'wb'))
  fd:write(render_script_src)
  fd:close()
end

local function cache_put(source, entry)
  if not entry or entry.err then
    return
  end
  if cache[source] ~= nil then
    cache[source] = entry
    return
  end
  while #cache_order >= CACHE_MAX do
    local oldest = table.remove(cache_order, 1)
    if oldest ~= nil then
      cache[oldest] = nil
    end
  end
  cache[source] = entry
  table.insert(cache_order, source)
end

local function format_output(out)
  local out_lines = vim.split(out:gsub('\r\n', '\n'):gsub('\n+$', ''), '\n', { plain = true })
  local max_w = 0
  for _, l in ipairs(out_lines) do
    local w = vim.fn.strdisplaywidth(l)
    if w > max_w then
      max_w = w
    end
  end
  return { lines = out_lines, max_width = max_w }
end

function M.install(on_done)
  if vim.fn.executable('npm') ~= 1 then
    vim.notify('npm is required to install beautiful-mermaid', vim.log.levels.ERROR)
    return
  end

  vim.fn.mkdir(renderer_dir, 'p')
  ensure_render_script()
  vim.notify('Installing ' .. package_spec .. ' in ' .. renderer_dir .. '...', vim.log.levels.INFO)

  local npm_cmd = vim.fn.has('win32') == 1 and 'npm.cmd' or 'npm'
  vim.system(
    { npm_cmd, 'install', '--ignore-scripts', '--no-audit', '--no-fund', '--prefix', renderer_dir, package_spec },
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code ~= 0 then
        vim.notify('beautiful-mermaid install failed: ' .. (res.stderr or ''), vim.log.levels.ERROR)
        return
      end
      warned_missing = false
      vim.notify('beautiful-mermaid installed', vim.log.levels.INFO)
      if on_done then
        on_done()
      end
    end)
  )
end

local function parse_blocks(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local blocks = {}
  local in_block = false
  local fence_char, fence_len = nil, 0
  local start_line = 0
  local body = {}

  for lnum, line in ipairs(lines) do
    if in_block then
      local close = line:match('^%s*(' .. fence_char .. '+)%s*$')
      if close and #close >= fence_len then
        table.insert(blocks, {
          start_line = start_line,
          end_line = lnum,
          source = table.concat(body, '\n'),
        })
        in_block = false
        body = {}
      else
        table.insert(body, line)
      end
    else
      local fence, lang = line:match('^%s*(```+)%s*(%S*)')
      if not fence then
        fence, lang = line:match('^%s*(~~~+)%s*(%S*)')
      end
      if fence and lang and lang:lower() == 'mermaid' then
        in_block = true
        fence_char = fence:sub(1, 1)
        fence_len = #fence
        start_line = lnum
        body = {}
      end
    end
  end

  return blocks
end

local function render_sources(sources, cb)
  if #sources == 0 then
    cb({})
    return
  end

  local results = {}
  local pending = 0
  local to_fetch = {}
  local queued = {}

  for _, src in ipairs(sources) do
    if cache[src] == nil and inflight[src] == nil and not queued[src] then
      queued[src] = true
      table.insert(to_fetch, src)
    end
  end

  if #to_fetch > 0 and vim.fn.executable('node') ~= 1 then
    local missing_err = { err = 'node not found in PATH' }
    for i, src in ipairs(sources) do
      if cache[src] ~= nil then
        results[i] = cache[src]
      elseif inflight[src] ~= nil then
        pending = pending + 1
        table.insert(inflight[src], function(entry)
          results[i] = entry
          pending = pending - 1
          if pending == 0 then
            cb(results)
          end
        end)
      else
        results[i] = missing_err
      end
    end
    if pending == 0 then
      cb(results)
    end
    return
  end

  for _, src in ipairs(to_fetch) do
    inflight[src] = {}
  end

  for i, src in ipairs(sources) do
    if cache[src] ~= nil then
      results[i] = cache[src]
    else
      pending = pending + 1
      table.insert(inflight[src], function(entry)
        results[i] = entry
        pending = pending - 1
        if pending == 0 then
          cb(results)
        end
      end)
    end
  end

  if pending == 0 then
    cb(results)
    return
  end

  if #to_fetch == 0 then
    return
  end

  ensure_render_script()

  vim.system(
    { 'node', render_script, '--batch' },
    { stdin = vim.json.encode(to_fetch), text = true },
    vim.schedule_wrap(function(res)
      local decoded = nil
      if res.code == 0 and res.stdout and #res.stdout > 0 then
        local ok, parsed = pcall(vim.json.decode, res.stdout)
        if ok and type(parsed) == 'table' then
          decoded = parsed
        end
      end

      local fallback_err = (res.stderr or 'render failed'):match('[^\r\n]+') or 'render failed'

      for idx, src in ipairs(to_fetch) do
        local item = decoded and decoded[idx] or nil
        local entry
        if type(item) == 'table' and type(item.out) == 'string' and #item.out > 0 then
          entry = format_output(item.out)
          cache_put(src, entry)
        elseif type(item) == 'table' and type(item.err) == 'string' and #item.err > 0 then
          entry = { err = item.err:match('[^\r\n]+') or item.err }
        else
          entry = { err = fallback_err }
        end

        local waiters = inflight[src] or {}
        inflight[src] = nil
        for _, fn in ipairs(waiters) do
          fn(entry)
        end
      end
    end)
  )
end

local function render_source(source, cb)
  render_sources({ source }, function(results)
    cb(results[1])
  end)
end

local function win_text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  local textoff = info and info.textoff or 0
  return math.max(20, vim.api.nvim_win_get_width(win) - textoff)
end

function M.clear(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

function M.render_buffer(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].mermaid_enabled == false then
    M.clear(buf)
    return
  end

  local blocks = parse_blocks(buf)
  if #blocks == 0 then
    M.clear(buf)
    return
  end

  if not is_installed() then
    if not warned_missing then
      warned_missing = true
      vim.notify('Mermaid renderer not installed. Run :MermaidInstall or press <leader>md.', vim.log.levels.INFO)
    end
    return
  end

  local sources = {}
  for i, block in ipairs(blocks) do
    sources[i] = block.source
  end

  render_sources(sources, function(results)
    if not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].mermaid_enabled == false then
      return
    end
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

    local win = vim.fn.bufwinid(buf)
    local wrapped = win ~= -1 and vim.wo[win].wrap or false
    local max_fit = win ~= -1 and win_text_width(win) or 100
    local line_count = vim.api.nvim_buf_line_count(buf)

    for i, block in ipairs(blocks) do
      local entry = results[i]
      -- render-markdown.nvim sets `conceal_lines = ''` on the closing ``` fence,
      -- which hides any virt_lines attached to that row. Attach to the line after
      -- the closing fence (virt_lines_above = true), or the last body line at EOF.
      local row, above
      if block.end_line < line_count then
        row, above = block.end_line, true
      else
        row, above = math.max(0, block.end_line - 2), false
      end

      if entry and entry.lines then
        local virt_lines = {}
        if wrapped and entry.max_width > max_fit then
          local hint = string.format(
            '  ◇ Mermaid diagram (%dx%d, wider than window) — <leader>md to open pannable view',
            entry.max_width,
            #entry.lines
          )
          table.insert(virt_lines, { { hint, 'DiagnosticInfo' } })
        else
          for _, l in ipairs(entry.lines) do
            table.insert(virt_lines, { { l, 'Normal' } })
          end
        end
        vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
          virt_lines = virt_lines,
          virt_lines_above = above,
        })
      elseif entry and entry.err then
        vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
          virt_lines = { { { '  ◇ Mermaid render error: ' .. entry.err, 'DiagnosticWarn' } } },
          virt_lines_above = above,
        })
      end
    end
  end)
end

function M.toggle(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  vim.b[buf].mermaid_enabled = vim.b[buf].mermaid_enabled == false
  if vim.b[buf].mermaid_enabled then
    M.render_buffer(buf)
    vim.notify('Mermaid inline diagrams enabled', vim.log.levels.INFO)
  else
    M.clear(buf)
    vim.notify('Mermaid inline diagrams disabled', vim.log.levels.INFO)
  end
end

local function find_target_block(buf, cursor_line)
  local blocks = parse_blocks(buf)
  if #blocks == 0 then
    return nil
  end
  for _, b in ipairs(blocks) do
    if cursor_line >= b.start_line and cursor_line <= b.end_line then
      return b
    end
  end
  local best, best_dist = blocks[1], math.huge
  for _, b in ipairs(blocks) do
    local dist = math.min(math.abs(cursor_line - b.start_line), math.abs(cursor_line - b.end_line))
    if dist < best_dist then
      best, best_dist = b, dist
    end
  end
  return best
end

function M.open_float(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local block = find_target_block(buf, cursor_line)
  if not block then
    vim.notify('No Mermaid diagram found in buffer', vim.log.levels.INFO)
    return
  end

  if not is_installed() then
    M.install(function()
      M.render_buffer(buf)
      M.open_float(buf)
    end)
    return
  end

  render_source(block.source, function(entry)
    if entry.err then
      vim.notify('Mermaid render error: ' .. entry.err, vim.log.levels.ERROR)
      return
    end

    local fbuf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(fbuf, 0, -1, false, entry.lines)
    vim.bo[fbuf].modifiable = false
    vim.bo[fbuf].bufhidden = 'wipe'
    vim.bo[fbuf].filetype = 'mermaid_ascii'

    local max_w = math.floor(vim.o.columns * 0.92)
    local max_h = math.floor((vim.o.lines - vim.o.cmdheight) * 0.85)
    local width = math.min(max_w, math.max(40, entry.max_width + 2))
    local height = math.min(max_h, math.max(5, #entry.lines))

    local win = vim.api.nvim_open_win(fbuf, true, {
      relative = 'editor',
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      style = 'minimal',
      border = 'rounded',
      title = string.format(' Mermaid (%dx%d) — H/L or ←/→ fast pan, q close ', entry.max_width, #entry.lines),
      title_pos = 'center',
    })

    vim.wo[win].wrap = false
    vim.wo[win].cursorline = false

    local close = function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end
    local opts = { buffer = fbuf, silent = true }
    vim.keymap.set('n', 'q', close, opts)
    vim.keymap.set('n', '<Esc>', close, opts)
    vim.keymap.set('n', 'H', '20zh', opts)
    vim.keymap.set('n', 'L', '20zl', opts)
    vim.keymap.set('n', '<Left>', '20zh', opts)
    vim.keymap.set('n', '<Right>', '20zl', opts)
  end)
end

function M.attach(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.b[buf].mermaid_attached then
    return
  end
  vim.b[buf].mermaid_attached = true

  local group = vim.api.nvim_create_augroup('MarkdownMermaid_' .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWritePost', 'InsertLeave', 'WinResized' }, {
    group = group,
    buffer = buf,
    callback = function()
      M.render_buffer(buf)
    end,
  })

  if vim.fn.exists(':MermaidInstall') == 0 then
    vim.api.nvim_create_user_command('MermaidInstall', function()
      local cur = vim.api.nvim_get_current_buf()
      M.install(function()
        M.render_buffer(cur)
      end)
    end, { desc = 'Install beautiful-mermaid renderer' })
  end

  M.render_buffer(buf)
end

return M
