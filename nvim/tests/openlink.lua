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

-- Command can change without another mouse event. Check the actual
-- window-local match, including its byte range and removal.
local hover = require('config.link_hover')
local hl = vim.api.nvim_get_hl(0, { name = 'CmdLink', link = false })
check('Catppuccin blue text and underline', hl.underline and hl.fg == 0x89b4fa and hl.sp == hl.fg)
local held = false
local function command_down() return held end
local function move(row, col) hover.move({ winid = win, line = row, column = col, wincol = 12 }, command_down) end
local function underline()
  for _, match in ipairs(vim.fn.getmatches(win)) do
    if match.group == 'CmdLink' then return match.pos1 end
  end
end
move(1, 28)
check('bare link has no preview or ordinary underline', not underline() and not hover.statusline())
held = true
check('press over still link', vim.wait(500, function() return vim.deep_equal(underline(), { 1, 1, #url }) end))
check('hover stays in the pointed window', #vim.fn.getmatches(active) == 0 and vim.api.nvim_get_current_win() == active)
held = false
check('release over still link', vim.wait(500, function() return not underline() end))
move(2, 8)
check('Markdown label previews without Command', hover.statusline() == 'https://example.com/x' and not underline())
held = true
move(2, 8)
check('Markdown label and destination', vim.deep_equal(underline(), { 2, 5, #'[guide](https://example.com/x)' }))
move(2, #links - 1)
local start = links:find('https://example.org', 1, true)
check('second link excludes final period', vim.deep_equal(underline(), { 2, start, #links - start }))
check('bare link restores filename', not hover.statusline())
move(2, 3)
check('leaving the link clears the underline', not underline())
local buf = vim.api.nvim_win_get_buf(win)
vim.api.nvim_buf_set_lines(buf, 3, -1, false, { '[label](https://e.test/%20%{1})', 'π = sum_values(42)' })
move(4, 3)
local status = vim.api.nvim_eval_statusline(hover.statusline(), { maxwidth = 80 })
check('statusline treats URL as literal text', status.str == 'https://e.test/%20%{1}')
vim.api.nvim_exec_autocmds('FocusLost', { group = 'CmdLinkHover' })
check('losing focus clears underline and preview', not underline() and not hover.statusline())

check('symbol without a language server passes through', click(5, 8) == '<LeftMouse>')
local clients = vim.lsp.get_clients
vim.lsp.get_clients = function(filter)
  if filter.bufnr == buf and filter.method == 'textDocument/definition' then return { {} } end
  return {}
end
move(5, 8)
check('definition hover uses byte columns in the clicked split', vim.deep_equal(underline(), { 5, 6, 10 }))
check(
  'native click positions cursor before definition',
  click(5, 8) == '<LeftMouse><Cmd>lua vim.lsp.buf.definition()<CR>'
)
check('punctuation and numbers pass through', click(5, 16) == '<LeftMouse>' and click(5, 17) == '<LeftMouse>')
local web = openlink.target_at({ winid = win, line = 1, column = 28, wincol = 36 })
check('web link takes priority over definitions', web and web.url == url)
vim.lsp.get_clients = clients
move(5, 8)
check('no underline after language server detaches', not underline())

if failures > 0 then
  print(failures .. ' FAILURES')
  os.exit(1)
end
print('openlink: all pass')
