if vim.fn.executable('jq') ~= 1 then
  return
end

local buf = vim.api.nvim_get_current_buf()
vim.bo[buf].formatprg = 'jq .'

local function run_jq(jq_args, label)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local cmd = vim.list_extend({ 'jq' }, jq_args)
  local res = vim.system(cmd, { stdin = table.concat(lines, '\n'), text = true }):wait()
  if res.code ~= 0 then
    local msg = (res.stderr or 'jq failed'):match('[^\r\n]+') or 'jq failed'
    vim.notify('jq error: ' .. msg, vim.log.levels.ERROR)
    return
  end

  local output = (res.stdout or ''):gsub('\r\n', '\n'):gsub('\n+$', '')
  local new_lines = output == '' and {} or vim.split(output, '\n', { plain = true })
  local view = vim.fn.winsaveview()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, new_lines)
  pcall(vim.fn.winrestview, view)
  vim.notify('JSON ' .. label, vim.log.levels.INFO)
end

local function map(lhs, rhs, desc)
  vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, desc = desc })
end

map('<leader>jf', function()
  run_jq({ '.' }, 'formatted (jq)')
end, 'Format JSON (jq)')

map('<leader>js', function()
  run_jq({ '-S', '.' }, 'formatted & sorted (jq -S)')
end, 'Format & sort JSON keys (jq -S)')

map('<leader>jc', function()
  run_jq({ '-c', '.' }, 'compacted (jq -c)')
end, 'Compact JSON (jq -c)')
