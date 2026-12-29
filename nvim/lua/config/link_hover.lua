-- Ghostty reports mouse motion but no event for Command alone. Watch the
-- modifier only while resting on a clickable URL, including a still pointer.
local M = {}
local target

local function hide()
  if target.id then
    pcall(vim.fn.matchdelete, target.id, target.win)
    target.id = nil
  end
end

local function clear()
  if not target then return end
  target.timer:close()
  hide()
  target = nil
end

local function refresh()
  if not target then return end
  if not vim.api.nvim_win_is_valid(target.win) then return clear() end
  if not target.command_down() then return hide() end
  if not target.id then
    local pos = { target.line, target.first, target.last - target.first + 1 }
    target.id = vim.fn.matchaddpos('Underlined', { pos }, 10, -1, { window = target.win })
    -- A documentation float can itself contain the hovered link.
    if vim.api.nvim_win_get_config(target.win).relative == '' then require('config.mouse_hover').close() end
  end
end

function M.move(mouse, command_down)
  local _, first, last = require('config.openlink').web_at(mouse)
  if not first then return clear() end
  if
    not target
    or target.win ~= mouse.winid
    or target.line ~= mouse.line
    or target.first ~= first
    or target.last ~= last
  then
    clear()
    target = {
      win = mouse.winid,
      line = mouse.line,
      first = first,
      last = last,
      command_down = command_down,
      timer = vim.uv.new_timer(),
    }
    target.timer:start(40, 40, function()
      if target and command_down() ~= (target.id ~= nil) then vim.schedule(refresh) end
    end)
  end
  refresh()
  return target and target.id ~= nil
end

local group = vim.api.nvim_create_augroup('CmdLinkHover', { clear = true })
vim.api.nvim_create_autocmd({ 'FocusLost', 'VimSuspend', 'TabLeave' }, { group = group, callback = clear })
vim.api.nvim_create_autocmd('WinClosed', {
  group = group,
  callback = function(event)
    if target and target.win == tonumber(event.match) then clear() end
  end,
})
-- The text under a stationary pointer can change without a mouse event.
vim.api.nvim_create_autocmd({ 'WinScrolled', 'BufWinEnter', 'TextChanged', 'TextChangedI' }, {
  group = group,
  callback = function()
    if target then M.move(vim.fn.getmousepos(), target.command_down) end
  end,
})

return M
