-- Run: nvim --headless --noplugin -l nvim/tests/terminal_scroll.lua
-- Use a real event loop so keyboard input and mouse events follow the
-- same mode transitions as an interactive ToggleTerm window.
local runtime = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local child = vim.fn.jobstart(
  { vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
  { rpc = true }
)
assert(child > 0)
local function rpc(method, ...) return vim.rpcrequest(child, 'nvim_' .. method, ...) end
local function lua(src, ...) return rpc('exec_lua', src, { ... }) end
local function mode() return rpc('get_mode').mode end
local function input(keys) rpc('input', keys) end
local function wait_for(name, fn)
  assert(vim.wait(3000, fn, 20), name .. ' (mode ' .. mode() .. ')')
  print('PASS: ' .. name)
end

local function test()
  lua(
    [[
    vim.o.columns, vim.o.lines, vim.o.mouse, vim.o.shell = 140, 36, 'a', '/bin/sh'
    vim.opt.rtp:prepend(...)
    vim.opt.rtp:append(vim.fn.stdpath('data') .. '/lazy/toggleterm.nvim')
    local function copy(lines) vim.g.copied = lines end
    local function paste() return vim.g.copied or {} end
    vim.g.clipboard = { name = 'test', copy = { ['+'] = copy, ['*'] = copy },
      paste = { ['+'] = paste, ['*'] = paste }, cache_enabled = 0 }
    for _, spec in ipairs(require('plugins.editor')) do
      if spec[1] == 'akinsho/toggleterm.nvim' then require('toggleterm').setup(spec.opts) end
    end
    require('config.keymaps.terminal')
    require('config.terminal_input').setup()
  ]],
    runtime
  )
  local editor = rpc('get_current_win')
  input('<D-t>')
  wait_for('new terminal takes input', function() return mode() == 't' end)
  local buf = rpc('get_current_buf')
  local function ready() return rpc('get_current_buf') == buf and mode() == 't' end
  local function views() return lua('return #vim.fn.win_findbuf(...)', buf) end
  local function mouse(button, action, col)
    local pos = rpc('win_get_position', 0)
    rpc('input_mouse', button, action, '', 0, pos[1] + 6, pos[2] + col)
    vim.wait(60)
    assert(ready(), 'lost terminal input after mouse ' .. action)
  end
  input('i=0; while [ $i -lt 120 ]; do echo row-$i; i=$((i+1)); done<CR>')
  wait_for('shell has scrollback', function() return rpc('buf_line_count', buf) >= 120 end)
  mouse('wheel', 'up', 3)
  wait_for('scrollback leaves the job focused', function() return views() == 2 and ready() end)
  mouse('wheel', 'up', 3)
  mouse('left', 'press', 1)
  mouse('left', 'drag', 4)
  mouse('left', 'release', 4)
  input('<D-c>')
  wait_for('Cmd+C copies just the drag', function() return vim.deep_equal(lua('return vim.g.copied'), { 'row-' }) end)
  input('echo shell-$((123+456))<CR>')
  wait_for(
    'first keystroke after copying goes to the shell',
    function()
      return ready() and views() == 1 and vim.tbl_contains(rpc('buf_get_lines', buf, 0, -1, false), 'shell-579')
    end
  )
  for _, button in ipairs({ 'left', 'wheel' }) do
    lua(
      [[
      local button = ...
      local pos = vim.api.nvim_win_get_position(0)
      local function send(action) vim.api.nvim_input_mouse(button, action, '', 0, pos[1] + 6, pos[2] + 2) end
      if button == 'left' then send('press'); send('release') else send('up') end
      vim.api.nvim_input('echo ' .. button .. '-$((5+6))<CR>')
    ]],
      button
    )
    wait_for(
      'typing queued with ' .. button .. ' reaches the job',
      function() return ready() and vim.tbl_contains(rpc('buf_get_lines', buf, 0, -1, false), button .. '-11') end
    )
  end
  mouse('left', 'press', 1)
  mouse('left', 'release', 1)
  local pos = rpc('win_get_position', 0)
  for _ = 1, 2 do
    rpc('input_mouse', 'left', 'press', '', 0, pos[1] + 6, pos[2] + 3)
    rpc('input_mouse', 'left', 'release', '', 0, pos[1] + 6, pos[2] + 3)
  end
  vim.wait(60)
  wait_for('quick clicks keep the shell ready', ready)
  mouse('wheel', 'up', 4)
  mouse('wheel', 'down', 4)
  wait_for('scrolling back to the prompt follows output', function() return views() == 1 end)
  mouse('wheel', 'up', 4)
  assert(rpc('paste', 'echo pasted', false, -1))
  wait_for('paste shows the prompt without an extra key', function() return ready() and views() == 1 end)
  input('<CR>')
  wait_for(
    'pasted command reaches the shell',
    function() return vim.tbl_contains(rpc('buf_get_lines', buf, 0, -1, false), 'pasted') end
  )
  mouse('wheel', 'up', 4)
  input([[<C-\>]])
  wait_for('toggle leaves the editor focused', function() return rpc('get_current_win') == editor and views() == 0 end)
  input([[<C-\>]])
  wait_for('same job reopens at the prompt', function() return ready() and views() == 1 end)
  lua("vim.cmd('stopinsert')")
  vim.wait(80)
  wait_for('forced Terminal-Normal resumes typing', ready)
  input('<D-t>')
  wait_for('opening a second job stays in input', function() return mode() == 't' and rpc('get_current_buf') ~= buf end)
  input('<D-1>')
  wait_for('slot switch resumes input', ready)
  input('<D-]>')
  wait_for('next job takes input', function() return mode() == 't' and rpc('get_current_buf') ~= buf end)
  input('<D-[>')
  wait_for('previous job takes input', ready)
  input('exit<CR>')
  wait_for(
    'shell exit leaves the editor focused',
    function() return rpc('get_current_win') == editor and mode() == 'n' end
  )
end

local ok, err = xpcall(test, debug.traceback)
vim.rpcnotify(child, 'nvim_command', 'qa!')
vim.fn.jobwait({ child }, 3000)
if not ok then error(err) end
