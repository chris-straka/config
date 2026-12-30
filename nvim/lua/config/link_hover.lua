-- Ghostty reports mouse motion but no event for Command alone. Watch the
-- modifier only over a web link or a symbol with definition support.
local M = {}
local target

local function colors()
  local palette = package.loaded.catppuccin and require('catppuccin.palettes').get_palette()
  local blue = palette and palette.blue or '#89b4fa'
  vim.api.nvim_set_hl(0, 'CmdLink', { fg = blue, sp = blue, underline = true })
end

local function preview(url)
  if M.preview == url then return end
  M.preview = url
  local bar = package.loaded.lualine
  if bar then bar.refresh({ place = { 'statusline' } }) end
end

-- Keep the host visible on long URLs. Escape statusline directives,
-- including percent-encoded characters in a link supplied by the file.
function M.statusline()
  if not M.preview then return end
  local url = M.preview
  local limit = math.max(24, vim.o.columns - 70)
  if vim.fn.strdisplaywidth(url) > limit then url = vim.fn.strcharpart(url, 0, limit - 1) .. '…' end
  return (url:gsub('%%', '%%%%'))
end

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
  preview(nil)
end

local function refresh()
  if not target then return end
  if not vim.api.nvim_win_is_valid(target.win) then return clear() end
  if not target.command_down() then return hide() end
  if not target.id then
    local pos = { target.line, target.first, target.last - target.first + 1 }
    target.id = vim.fn.matchaddpos('CmdLink', { pos }, 10, -1, { window = target.win })
    -- A documentation float can itself contain the hovered link.
    if vim.api.nvim_win_get_config(target.win).relative == '' then require('config.mouse_hover').close() end
  end
end

function M.move(mouse, command_down)
  local hit = require('config.openlink').target_at(mouse)
  if not hit then return clear() end
  if
    not target
    or target.win ~= mouse.winid
    or target.line ~= mouse.line
    or target.first ~= hit.first
    or target.last ~= hit.last
  then
    clear()
    target = {
      win = mouse.winid,
      line = mouse.line,
      first = hit.first,
      last = hit.last,
      command_down = command_down,
      timer = vim.uv.new_timer(),
    }
    target.timer:start(40, 40, function()
      if target and command_down() ~= (target.id ~= nil) then vim.schedule(refresh) end
    end)
  end
  preview(hit.preview)
  refresh()
  return target and target.id ~= nil
end

local group = vim.api.nvim_create_augroup('CmdLinkHover', { clear = true })
colors()
vim.api.nvim_create_autocmd('ColorScheme', { group = group, callback = colors })
vim.api.nvim_create_autocmd({ 'FocusLost', 'VimSuspend', 'TabLeave' }, { group = group, callback = clear })
vim.api.nvim_create_autocmd('WinClosed', {
  group = group,
  callback = function(event)
    if target and target.win == tonumber(event.match) then clear() end
  end,
})
-- The text under a stationary pointer can change without a mouse event.
vim.api.nvim_create_autocmd({ 'WinScrolled', 'BufWinEnter', 'TextChanged', 'TextChangedI', 'TextChangedT' }, {
  group = group,
  callback = function()
    if target then M.move(vim.fn.getmousepos(), target.command_down) end
  end,
})

return M
