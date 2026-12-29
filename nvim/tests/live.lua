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
    if m[4].virt_text then
      local text = table.concat(vim.tbl_map(function(c) return c[1] end, m[4].virt_text))
      out[m[2] + 1] = (out[m[2] + 1] or '') .. vim.trim(text)
    end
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
check('error on the failing line', got[3] == '✗ IndexError: list index out of range', got)

-- Reads cur.next after cur became None: must not raise in the user's code.
got = try(
  'from _ds import ListNode\ncur, prev = ListNode(1), None\ncur.next = None\nwhile cur:\n    cur.next, prev, cur = prev, cur, cur.next\nprint("ok")',
  function(s) return s[6] ~= nil end
)
check('_ds import and list reversal', got[6] == 'ok', got)

-- SIGALRM can interrupt either the loop condition or its body.
local function stopped_in_loop(lines)
  return (lines[2] or ''):find('stopped after 2s', 1, true) ~= nil
    or (lines[3] or ''):find('stopped after 2s', 1, true) ~= nil
end
got = try('i = 0\nwhile True:\n    i += 1', stopped_in_loop)
check('infinite loop is stopped and located', stopped_in_loop(got), got)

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

-- Starting by itself: one-off files only, in the read-only sandbox.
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

open(dir .. '/one/r.py', {
  'import os, subprocess',
  'names = sorted(os.listdir("."))',
  'text = open("a.py").read()',
  'out = subprocess.run(["ls", "a.py"], capture_output=True, text=True).stdout',
})
settle(function() return shown()[4] ~= nil end)
check('one-off reads files on its own', (shown()[3] or ''):find('import math', 1, true) ~= nil, shown())
check('one-off runs subprocesses on its own', shown()[4] == "'a.py\\n'", shown())

local victim = vim.inspect(dir .. '/one/a.py')
open(dir .. '/one/s.py', { 'import subprocess', 'code = subprocess.run(["rm", "-f", ' .. victim .. ']).returncode' })
settle(function() return shown()[2] ~= nil end)
check('subprocess cannot delete on its own', shown()[2] == '1' and vim.uv.fs_stat(dir .. '/one/a.py') ~= nil, shown())

open(dir .. '/one/n.py', { 'import socket', 'socket.create_connection(("127.0.0.1", 9), 1)' })
settle(function() return shown()[2] ~= nil end)
check('network refused on its own', (shown()[2] or ''):find('runs it for real', 1, true) ~= nil, shown())

open(dir .. '/one/b.py', { 'from pathlib import Path', 'Path(' .. vim.inspect(canary) .. ').touch()', 'x = 1' })
settle(function() return shown()[2] ~= nil end)
check('write refused, explained on its line', (shown()[2] or ''):find('runs it for real', 1, true) ~= nil, shown())
check('nothing was written', vim.uv.fs_stat(canary) == nil)
live.toggle()
settle(function() return shown()[3] ~= nil end)
check('one key press runs it for real', shown()[3] == '1' and vim.uv.fs_stat(canary) ~= nil, shown())

local pidfile = dir .. '/pid'
open(dir .. '/one/k.py', {
  'import subprocess',
  'p = subprocess.Popen(["sleep", "60"])',
  'open(' .. vim.inspect(pidfile) .. ', "w").write(str(p.pid))',
})
settle(function() return shown()[3] ~= nil end)
live.toggle()
settle(function() return vim.uv.fs_stat(pidfile) ~= nil and not (shown()[3] or '✗'):find('✗', 1, true) end)
settle()
local pid = vim.uv.fs_stat(pidfile) and tonumber(vim.fn.readfile(pidfile)[1])
check('background children are cleared up', pid ~= nil and vim.uv.kill(pid, 0) ~= 0, pid)
live.toggle()

open(
  dir .. '/one/c.py',
  { 'def used(): return 1', 'def f(x):', '    if x:', '        return 1', '    return 2', 'f(0)', '1 / 0' }
)
settle(function() return shown()[7] ~= nil end)
local gutter = {}
for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, live.ns, 0, -1, { details = true })) do
  if m[4].number_hl_group then gutter[m[2] + 1] = m[4].number_hl_group end
end
check(
  'line numbers show ran, not run and failed',
  gutter[5] == 'LiveRan' and gutter[4] == nil and gutter[7] == 'LiveFailed',
  gutter
)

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
