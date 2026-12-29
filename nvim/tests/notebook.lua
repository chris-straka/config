-- nvim --headless --noplugin -l ~/.config/nvim/tests/notebook.lua
if vim.fn.executable('jupytext') == 0 then
  print('SKIP: jupytext missing')
  return
end
vim.opt.rtp:prepend(vim.fn.stdpath('config'))
require('config.notebook').setup()
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
local base = dir .. '/test notebook'
local path = base .. '.ipynb'
local notebook = [[{
  "cells":[
    {"id":"intro","cell_type":"markdown","source":["# Topic"],"metadata":{}},
    {"id":"program","cell_type":"code","execution_count":2,"metadata":{},
     "outputs":[{"output_type":"stream","name":"stdout","text":["42\n"]}],"source":["print(42)"]}
  ],
  "metadata":{"kernelspec":{"name":"python3","display_name":"Python 3","language":"python"},"custom":"keep"},
  "nbformat":4,"nbformat_minor":5
}]]
local function test()
  vim.fn.writefile(vim.split(notebook, '\n'), path)
  vim.fn.writefile({ 'unrelated' }, base .. '.md')
  vim.cmd.edit(vim.fn.fnameescape(path))
  assert(vim.bo.filetype == 'markdown' and vim.bo.buftype == 'acwrite' and not vim.bo.modified)
  for _, heading in ipairs({ 'First', 'Second' }) do
    local row = vim.fn.search('^# ', 'w')
    assert(row > 0)
    vim.api.nvim_set_current_line('# ' .. heading)
    vim.cmd.write()
    assert(not vim.bo.modified)
    local saved = vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
    assert(saved.metadata.custom == 'keep' and saved.cells[1].source[1] == '# ' .. heading)
    local code = saved.cells[2]
    assert(code.id == 'program' and code.execution_count == 2 and code.outputs[1].text[1] == '42\n')
    assert(vim.fn.readfile(base .. '.md')[1] == 'unrelated')
  end
  vim.cmd('edit!')
  assert(vim.fn.search('^# Second$', 'w') > 0)
  vim.api.nvim_set_current_line('# Unsaved')
  local saved = vim.fn.readfile(path)
  local before = vim.env.PATH
  vim.env.PATH = dir
  local ok = pcall(vim.cmd.write)
  vim.env.PATH = before
  assert(not ok and vim.bo.modified and vim.deep_equal(saved, vim.fn.readfile(path)))
  vim.fn.writefile({ 'external edit' }, path)
  assert(not pcall(vim.cmd.write) and vim.bo.modified and vim.fn.readfile(path)[1] == 'external edit')
  assert(#vim.fn.readdir(dir) == 2)
  local fresh = dir .. '/fresh.ipynb'
  vim.cmd('edit! ' .. vim.fn.fnameescape(fresh))
  assert(vim.bo.filetype == 'markdown' and not vim.bo.modified)
  vim.api.nvim_set_current_line('# New notebook')
  vim.cmd.write()
  assert(vim.json.decode(table.concat(vim.fn.readfile(fresh), '\n')).cells[1].source[1] == '# New notebook')
end
local ok, err = xpcall(test, debug.traceback)
vim.fn.delete(dir, 'rf')
assert(ok, err)
print('Notebook round trip, adjacent Markdown, conversion failure and stale writes passed')
