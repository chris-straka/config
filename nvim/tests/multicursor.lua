-- nvim --headless --noplugin -l ~/.config/nvim/tests/multicursor.lua
-- A real UI is important here. :normal! skips the replay/autosave race.
if vim.fn.has('nvim-0.13') == 0 then return end
local socket, path = vim.fn.tempname(), vim.fn.tempname() .. '.txt'
local original = { 'seen = set()', 'if item in seen:', '    seen.add(item)', 'seen_count = 0' }
local expected = { 'visited = set()', 'if item in visited:', '    visited.add(item)', 'seen_count = 0' }
vim.fn.writefile(original, path)
local child = vim.fn.jobstart({
  vim.v.progpath,
  '-i',
  'NONE',
  '--listen',
  socket,
  path,
  '-c',
  'set clipboard=',
}, { pty = true, width = 140, height = 40, on_stdout = function() end })
local rpc
local function test()
  assert(vim.wait(5000, function() return vim.uv.fs_stat(socket) ~= nil end))
  rpc = vim.fn.sockconnect('pipe', socket, { rpc = true })
  local function mode() return vim.rpcrequest(rpc, 'nvim_get_mode').mode end
  local function matches(lines)
    if not vim.deep_equal(vim.rpcrequest(rpc, 'nvim_buf_get_lines', 0, 0, -1, false), lines) then return false end
    -- The file can be renamed to a backup briefly while Neovim writes it.
    local ok, saved = pcall(vim.fn.readfile, path)
    return ok and vim.deep_equal(saved, lines)
  end
  assert(vim.wait(5000, function() return mode() == 'n' and matches(original) end))
  for _, keys in ipairs({ ' mc', 'zq*gvc' }) do
    vim.fn.chansend(child, 'gg0' .. keys)
    assert(vim.wait(3000, function() return mode() == 'i' end), 'failed to start ' .. keys)
    vim.fn.chansend(child, 'visited\27')
    assert(vim.wait(3000, function() return mode() == 'n' and matches(expected) end), 'incomplete change on disk')
    vim.fn.chansend(child, '\12u') -- Ctrl+L and one undo
    assert(vim.wait(3000, function() return matches(original) end), 'undo split by autosave')
  end
end
local ok, err = xpcall(test, debug.traceback)
if rpc then pcall(vim.rpcnotify, rpc, 'nvim_command', 'qa!') end
if vim.fn.jobwait({ child }, 2500)[1] == -1 then vim.fn.jobstop(child) end
vim.fn.delete(path)
assert(ok, err)
print('Multicursor changes and single undo passed')
