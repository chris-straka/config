-- Live Python values (config/live.lua + scripts/live_trace.py).
-- Run: nvim --headless --noplugin -l ~/.config/nvim/tests/live.lua
vim.opt.rtp:prepend(vim.env.HOME .. '/.config/nvim')
local live = require('config.live')
local failures = 0
local function check(name, ok, got)
  if not ok then failures = failures + 1 end
  print((ok and 'PASS: ' or 'FAIL: ') .. name .. (ok and '' or '\n  got ' .. vim.inspect(got)))
end

local dir = vim.fn.resolve(vim.fn.tempname())
vim.fn.mkdir(dir .. '/leetcode/_ds', 'p')
vim.fn.mkdir(dir .. '/leetcode/00001', 'p')
vim.fn.writefile({ 'class ListNode:', '    def __init__(self, v): self.val = v' }, dir .. '/leetcode/_ds/__init__.py')
vim.cmd('enew')
vim.api.nvim_buf_set_name(0, dir .. '/leetcode/00001/retry.py')
vim.bo.filetype = 'python'
local buf = vim.api.nvim_get_current_buf()

local function shown()
  local out = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, live.ns, 0, -1, { details = true })) do
    local chunk = m[4].virt_text[1]
    out[m[2] + 1] = (out[m[2] + 1] or '') .. vim.trim(chunk[1])
  end
  return out
end
-- Set the (unsaved) buffer, run, wait until `done` holds; returns the marks.
local function try(src, done)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(src, '\n'))
  live.run(buf)
  vim.wait(8000, function() return done(shown()) end, 20)
  return shown()
end

live.toggle()
local got = try(
  'def f(nums):\n    seen = {}\n    for i, n in enumerate(nums):\n        seen[n] = i\n    return seen\n\n\nprint(f([7, 8]))',
  function(s) return s[8] ~= nil end
)
check('print output on its line', got[8] == '{7: 0, 8: 1}', got)
check('loop targets per pass', got[3] == '0, 7 → 1, 8', got)
check('subscript write shows the container', got[4] == 'seen = {7: 0} → {7: 0, 8: 1}', got)
check('return value', got[5] == '{7: 0, 8: 1}', got)

got = try('res = []\nres.append(4)\nres[9]', function(s) return s[3] ~= nil end)
check('mutating call shows the receiver', got[2] == 'res = [4]', got)
check('error on the failing line', got[3] == 'IndexError: list index out of range', got)

-- Reads cur.next after cur became None: must not raise in the user's code.
got = try(
  'from _ds import ListNode\ncur, prev = ListNode(1), None\ncur.next = None\nwhile cur:\n    cur.next, prev, cur = prev, cur, cur.next\nprint("ok")',
  function(s) return s[6] ~= nil end
)
check('_ds import and list reversal', got[6] == 'ok', got)

got = try('i = 0\nwhile True:\n    i += 1', function(s) return s[3] ~= nil and s[3]:find('stopped') ~= nil end)
check('infinite loop is stopped and located', (got[3] or ''):find('stopped after 2s', 1, true) ~= nil, got)

got = try('x = (', function(s) return (s[1] or ''):find('SyntaxError') ~= nil end)
check('syntax error shown in normal mode', (got[1] or ''):find('SyntaxError', 1, true) ~= nil, got)

-- An edit alone triggers the run (debounced autocmd path).
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'y = 6 * 7' })
vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
vim.wait(5000, function() return shown()[1] == '42' end, 20)
check('edits re-run on their own', shown()[1] == '42', shown())
check('buffer never written', vim.fn.filereadable(dir .. '/leetcode/00001/retry.py') == 0)

live.run(buf)
live.toggle()
vim.wait(500, function() return false end)
check('toggle off clears, late result ignored', next(shown()) == nil, shown())

-- Starting by itself: one-off files only, and only compute-only code.
local canary = dir .. '/canary'
local function open(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile(lines, path)
  vim.cmd('edit! ' .. vim.fn.fnameescape(path))
  vim.bo.filetype = 'python'
  buf = vim.api.nvim_get_current_buf()
  live.auto(buf)
end
local function settle(done)
  vim.wait(done and 5000 or 700, done or function() return false end, 20)
end

open(dir .. '/one/a.py', { 'import math', 'x = math.gcd(4, 6)' })
settle(function() return shown()[2] ~= nil end)
check('one-off starts by itself', shown()[2] == '2', shown())
live.toggle()
live.auto(buf)
settle()
check('switched off stays off', next(shown()) == nil, shown())

local touch = { 'from pathlib import Path', 'Path(' .. vim.inspect(canary) .. ').touch()', 'x = 1' }
open(dir .. '/one/b.py', touch)
settle()
check('code that touches files is not auto-run', vim.uv.fs_stat(canary) == nil and next(shown()) == nil, shown())
live.toggle()
settle(function() return shown()[3] ~= nil end)
check('one key press runs it anyway', shown()[3] == '1' and vim.uv.fs_stat(canary) ~= nil, shown())

vim.fn.mkdir(dir .. '/proj', 'p')
vim.fn.writefile({}, dir .. '/proj/pyproject.toml')
open(dir .. '/proj/src/d.py', { 'x = 1' })
settle()
check('project file stays off', next(shown()) == nil, shown())
live.toggle()
settle(function() return shown()[1] ~= nil end)
check('project file can be switched on', shown()[1] == '1', shown())

vim.fn.delete(dir, 'rf')
print(failures == 0 and 'ALL PASS' or (failures .. ' FAILED'))
os.exit(failures == 0 and 0 or 1)
