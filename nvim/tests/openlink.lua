-- Unit test for config/openlink.lua link extraction (no framework).
-- Run: nvim --headless --noplugin -l ~/.config/nvim/tests/openlink.lua
local nvim = vim.env.HOME .. '/.config/nvim'
vim.opt.rtp:prepend(nvim)

local failures = 0
local function check(name, ok)
  if ok then
    print('PASS: ' .. name)
  else
    failures = failures + 1
    print('FAIL: ' .. name)
  end
end

local openlink = require('config.openlink')
local base = '/tmp'

-- Cursor exactly on a bare URL still opens it.
local r = openlink.extract('see https://example.com/a/b for details', 10, base)
check('bare url under cursor', r ~= nil and r.url == 'https://example.com/a/b')

-- Cursor elsewhere on a line holding one URL falls back to it (gx no
-- longer needs pixel-perfect placement to open the line's link).
r = openlink.extract('see https://example.com/a/b for details', 2, base)
check('url line fallback off-cursor', r ~= nil and r.url == 'https://example.com/a/b')

-- The fallback is URL-only: prose with a path-like token but the
-- cursor off it stays a miss (no surprise file jumps).
r = openlink.extract('edit src/main.lua then run it', 20, base)
check('no file line fallback', r == nil)

-- Markdown links keep cursor-precise behavior on the label.
r = openlink.extract('read [guide](https://example.com/x) now', 8, base)
check('markdown label opens url', r ~= nil and r.url == 'https://example.com/x')

-- Cmd-click targets the pointer, even when the keyboard cursor is in
-- another window. Stub only the browser handoff.
local url = 'https://leetcode.com/problems/number-of-connected-components-in-an-undirected-graph/'
local links = 'see [guide](https://example.com/x) or https://example.org/y?q=1#z.'
local win = vim.api.nvim_get_current_win()
vim.wo.number = true
vim.api.nvim_buf_set_lines(0, 0, -1, false, { url, links, 'docs/readme.md' })
vim.cmd('vnew')
local active = vim.api.nvim_get_current_win()
local opened, original = {}, vim.ui.open
vim.ui.open = function(dest) table.insert(opened, dest) end
local function click(row, col, wincol)
  return openlink.cmd_click({ winid = win, line = row, column = col, wincol = wincol or 12 })
end
check('click on bare URL handled', click(1, 28) == '')
check('click on Markdown label handled', click(2, 8) == '')
check('click on second URL handled', click(2, #links - 1) == '')
check('click on gutter passes through', click(1, 1, 1) == '<LeftMouse>')
check('click beyond text passes through', click(1, #url + 1) == '<LeftMouse>')
check('no line fallback on prose or space', click(2, 1) == '<LeftMouse>' and click(2, 4) == '<LeftMouse>')
check('click on punctuation passes through', click(2, #links) == '<LeftMouse>')
check('click on local path passes through', click(3, 3) == '<LeftMouse>')
local done = false
vim.schedule(function() done = true end)
assert(vim.wait(500, function() return done end))
vim.ui.open = original
check(
  'only clicked web links opened',
  vim.deep_equal(opened, { url, 'https://example.com/x', 'https://example.org/y?q=1#z' })
)
check('click leaves focus alone', vim.api.nvim_get_current_win() == active)

if failures > 0 then
  print(failures .. ' FAILURES')
  os.exit(1)
end
print('openlink: all pass')
