-- The tree keeps one width per project, grows when a name does not fit,
-- remembers it, and takes its columns from the gutter so code stays put.
-- Needs the real plugins. Run from an empty scratch dir:
--   nvim --headless --cmd "set lines=60" -c "luafile ~/.config/nvim/tests/tree_width.lua"
-- Start with room for a 65-column gutter on either side.
vim.o.columns = require('config.tree_width').center_width + 130
local failures = 0
local function check(name, ok, got)
  if not ok then failures = failures + 1 end
  print((ok and 'PASS: ' or 'FAIL: ') .. name .. ((ok or got == nil) and '' or ' (got ' .. vim.inspect(got) .. ')') .. '\n')
end
local function settle() vim.wait(500, function() return false end) end

local base = vim.fn.tempname()
vim.g.tree_width_file = base .. '/widths.json'
local long = 'AVeryLongJavaClassNameThatNeedsMoreThanForty.java'
for _, p in ipairs({ 'one/.git', 'one/deep', 'two/.git' }) do
  vim.fn.mkdir(base .. '/' .. p, 'p')
end
for _, f in ipairs({ 'one/Short.java', 'one/deep/' .. long, 'two/a.txt' }) do
  vim.fn.writefile({ 'x' }, base .. '/' .. f)
end
base = vim.uv.fs_realpath(base)

vim.wait(15000, function()
  local ok, state = pcall(require, 'no-neck-pain.state')
  return ok and state.enabled
end)
settle()
local tree = require('config.tree')
local api = require('nvim-tree.api')
if api.tree.is_visible() then tree.peek(false) end
vim.cmd('tcd ' .. base .. '/one')
vim.cmd('edit ' .. base .. '/one/Short.java')
settle()

local code = vim.api.nvim_get_current_win()
local function place() return { vim.api.nvim_win_get_position(code)[2], vim.api.nvim_win_get_width(code) } end
local function width() return vim.api.nvim_win_get_width(api.tree.winid()) end
local home = place()

tree.focus(false)
settle()
check('opens at 40 with a Java file showing', width() == 40, width())
check('opening leaves the code in place', vim.deep_equal(place(), home), { home, place() })

api.tree.expand_all()
settle()
local grown = width()
local fits = true
for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 1, -1, false)) do
  if vim.fn.strdisplaywidth(l) + vim.fn.getwininfo(api.tree.winid())[1].textoff > grown then fits = false end
end
check('grows until every name fits', grown > 40 and fits, grown)
check('growing leaves the code in place', vim.deep_equal(place(), home), { home, place() })
check('focus stays in the tree', api.tree.is_tree_buf())

api.tree.collapse_all()
settle()
check('collapsing keeps the grown width', width() == grown, width())
tree.focus(false)
settle()
check('closing leaves the code in place', vim.deep_equal(place(), home), { home, place() })
tree.focus(false)
settle()
check('reopening keeps the grown width', width() == grown, width())

tree.change_root(base .. '/two')
settle()
check('another project has its own width', width() == 40, width())
tree.change_root(base .. '/one/deep')
settle()
check('a subfolder uses its project width', width() == grown, width())

local saved = vim.json.decode(table.concat(vim.fn.readfile(vim.g.tree_width_file), '\n'))
check('width is saved for the project', saved[base .. '/one'] == grown, saved)
-- A fresh module stands in for the next nvim.
package.loaded['config.tree_width'] = nil
check('the next nvim starts at the saved width', require('config.tree_width').width() == grown)

-- One absurd name stops at the gutter.
vim.fn.writefile({ 'x' }, base .. '/one/' .. ('x'):rep(120))
tree.change_root(base .. '/one')
api.tree.reload()
settle()
check('growth stops inside the gutter', width() == 63, width())
check('code still in place at the limit', vim.deep_equal(place(), home), { home, place() })

tree.peek(false)
vim.o.columns = 153
settle()
local function text_width() return vim.api.nvim_win_get_width(code) - vim.fn.getwininfo(code)[1].textoff end
check('Java gets 100 text columns', text_width() == 100, text_width())
vim.fn.writefile({ '# Notes' }, base .. '/one/notes.md')
vim.fn.writefile({ 'def example():', '    pass' }, base .. '/two/example.py')
vim.fn.writefile({ '# Project' }, base .. '/two/README.md')
vim.cmd('edit ' .. base .. '/one/notes.md')
settle()
check('Markdown gets 90 text columns', text_width() == 90, text_width())
check('odd column goes to the right gutter', vim.deep_equal(place(), { 28, 96 }), place())
vim.o.columns = 154
settle()
check('even screen width still gives 90 text columns', text_width() == 90, text_width())
vim.o.columns = 153
settle()
tree.peek(false)
settle()
tree.peek(false)
settle()
check('closing the tree restores the reading width', text_width() == 90, text_width())
local function expect_width(file, expected)
  vim.cmd('edit ' .. base .. '/' .. file)
  settle()
  check(file .. ' gets ' .. expected .. ' text columns', text_width() == expected, text_width())
end

expect_width('two/example.py', 88)
vim.fn.writefile({ 'line-length = 100' }, base .. '/one/ruff.toml')
vim.fn.writefile({ 'x = 1' }, base .. '/one/deep/example.py')
expect_width('one/deep/example.py', 100)
expect_width('two/example.py', 88)
vim.fn.writefile({ 'const x = 1' }, base .. '/two/example.ts')
expect_width('two/example.ts', 80)
vim.fn.writefile({ 'fn main() {}' }, base .. '/two/main.rs')
expect_width('two/main.rs', 100)
vim.fn.writefile({ 'max_width = 120' }, base .. '/two/rustfmt.toml')
expect_width('two/example.ts', 80)
expect_width('two/main.rs', 120)
vim.fn.writefile({ 'max_width = 160' }, base .. '/two/rustfmt.toml')
expect_width('two/example.ts', 80)
vim.cmd('edit ' .. base .. '/two/main.rs')
settle()
check('a wide formatter target uses all available space', vim.deep_equal(place(), { 0, 153 }), place())
vim.cmd('edit ' .. base .. '/two/README.md')
settle()
check('a different project README gets 90 text columns', text_width() == 90, text_width())
vim.cmd('edit ' .. base .. '/two/a.txt')
settle()
check('plain text uses the prose width', text_width() == 90, text_width())
vim.cmd('edit ' .. base .. '/one/Short.java')
settle()
check('switching back to a loaded file restores its code width', text_width() == 100, text_width())
vim.o.columns = 96
settle()
check('small screens use the full width', vim.deep_equal(place(), { 0, 96 }), place())

vim.fn.delete(base, 'rf')
print(failures == 0 and 'ALL PASS' or (failures .. ' FAILED'))
vim.cmd(failures == 0 and 'qa!' or 'cq!')
