-- Edit notebooks as Markdown. Pipe the text through Jupytext so
-- opening a.ipynb never reads, overwrites or deletes a sibling a.md.
local M = {}
local api, uv = vim.api, vim.uv

local function read(path) return table.concat(vim.fn.readfile(path, 'b'), '\n') end

local function convert(args, input)
  local cmd = vim.list_extend({ 'jupytext' }, args)
  local result = vim.system(cmd, { stdin = input, text = true, timeout = 30000 }):wait()
  if result.code ~= 0 then error('Jupytext failed: ' .. vim.trim(result.stderr or '')) end
  return result.stdout
end

local function open(args)
  local buf = args.buf
  local path = vim.fn.resolve(args.match)
  local bo = vim.bo[buf]
  local digest
  api.nvim_clear_autocmds({ group = args.group, buffer = buf, event = 'BufWriteCmd' })
  bo.buftype = 'acwrite' -- Explicit :w only. Conversion can be slow.
  if uv.fs_stat(path) then
    local original = read(path)
    local ok, text = pcall(convert, { '--from', 'ipynb', '--to', 'md', '--output', '-' }, original)
    if not ok then
      -- Let the user inspect malformed JSON without autosaving over it.
      bo.filetype, bo.readonly = 'json', true
      api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(original, '\n'))
      bo.modified = false
      vim.notify(text, vim.log.levels.WARN)
      return
    end
    digest = vim.fn.sha256(original)
    api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text:gsub('\n$', ''), '\n'))
  end
  bo.filetype = 'markdown'
  bo.modified = false

  local function write(ev)
    assert(vim.fn.resolve(ev.match) == path, 'Save the notebook to its original path')
    assert(not bo.readonly and (not digest or vim.fn.filewritable(path) == 1), 'Notebook is read-only')
    local function unchanged()
      local same = digest and vim.fn.sha256(read(path)) == digest
      assert(same or (not digest and not uv.fs_lstat(path)), 'Notebook changed on disk. Reload before saving.')
    end
    unchanged()
    -- Update a private copy to retain outputs and cell IDs. Replace the
    -- original only after conversion succeeds and the source still matches.
    local dir = assert(uv.fs_mkdtemp(vim.fs.dirname(path) .. '/.nvim-ipynb-XXXXXX'))
    local staged = dir .. '/copy.ipynb'
    local ok, err = pcall(function()
      local cmd = { '--from', 'md', '--to', 'ipynb', '--output', staged }
      if digest then
        assert(uv.fs_copyfile(path, staged))
        table.insert(cmd, '--update')
      end
      local input = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n'
      convert(cmd, input)
      local output = read(staged)
      assert(vim.json.decode(output).cells, 'Jupytext returned an invalid notebook')
      unchanged()
      if digest then
        assert(uv.fs_rename(staged, path))
      else
        assert(uv.fs_link(staged, path)) -- Never replace a newly created file.
      end
      digest = vim.fn.sha256(output)
      bo.modified = false
    end)
    vim.fn.delete(dir, 'rf')
    if not ok then error(err) end
  end

  api.nvim_create_autocmd('BufWriteCmd', { group = args.group, buffer = buf, callback = write })
end

function M.setup()
  if vim.fn.executable('jupytext') == 0 then return end
  api.nvim_create_autocmd('BufReadCmd', {
    group = api.nvim_create_augroup('NotebookMarkdown', { clear = true }),
    pattern = '*.ipynb',
    callback = open,
  })
end

return M
