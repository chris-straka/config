-- Keep keyboard input on the shell, including while reading old output.
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('TerminalInput')
local history, anchor, tip
local idle_ms = 2000
local link_pressed = false
local up, down = vim.keycode('<ScrollWheelUp>'), vim.keycode('<ScrollWheelDown>')
local move, copy = vim.keycode('<MouseMove>'), vim.keycode('<D-c>')
local clicks, drag, release = {}, {}, {}
for count = 1, 4 do
  local prefix = count == 1 and '<' or '<' .. count .. '-'
  clicks[vim.keycode(prefix .. 'LeftMouse>')] = count
  drag[vim.keycode(prefix .. 'LeftDrag>')] = true
  release[vim.keycode(prefix .. 'LeftRelease>')] = true
end

local function clear_selection()
  if anchor and api.nvim_buf_is_valid(anchor[1]) then api.nvim_buf_clear_namespace(anchor[1], ns, 0, -1) end
  anchor, tip = nil, nil
end

local function reset()
  clear_selection()
  link_pressed = false
  local win = history
  history = nil
  if win and api.nvim_win_is_valid(win) then api.nvim_win_close(win, false) end
end

-- Track only a timestamp, separately for each shell. Looking at output
-- or moving the mouse shouldn't count as typing.
function M.idle()
  if not vim.b.toggle_number then return false end
  local last = vim.b.terminal_last_typed
  return not last or vim.uv.now() - last >= idle_ms
end

local function note_input()
  if api.nvim_get_mode().mode == 't' then vim.b.terminal_last_typed = vim.uv.now() end
end

-- Bracketed paste bypasses on_key. Leave Neovim's paste handling intact.
local paste = vim.paste
local function paste_input(lines, phase)
  if history or anchor then reset() end
  note_input()
  return paste(lines, phase)
end

-- Terminal input pins the cursor to the live prompt. Scroll a second,
-- unfocused view of the same buffer so the first keystroke reaches the
-- shell normally. Return to live output at the bottom.
local function scroll(direction)
  local win = api.nvim_get_current_win()
  local cfg = api.nvim_win_get_config(win)
  if cfg.relative == '' or cfg.external then return end
  local step = tonumber(vim.o.mousescroll:match('ver:(%d+)')) or 3
  local top = math.max(1, vim.fn.getwininfo(history or win)[1].topline + direction * step)
  if top >= vim.fn.line('w0') then return reset() end
  if not history then
    history = api.nvim_open_win(0, false, {
      relative = 'win',
      win = win,
      row = 0,
      col = 0,
      width = cfg.width,
      height = cfg.height,
      zindex = cfg.zindex + 1,
      style = 'minimal',
      border = 'none',
      focusable = false,
      mouse = true,
      noautocmd = true,
    })
    vim.wo[history].scrolloff = 0
  end
  api.nvim_win_call(history, function() vim.fn.winrestview({ topline = top, lnum = top, col = 0 }) end)
end

local function mouse_position()
  local p = vim.fn.getmousepos()
  if p.line > 0 and (p.winid == api.nvim_get_current_win() or p.winid == history) then
    return { api.nvim_get_current_buf(), p.line, math.max(1, p.column), 0 }
  end
end

local function select_to(p)
  if not p then return end
  tip = p
  api.nvim_buf_clear_namespace(anchor[1], ns, 0, -1)
  vim.hl.range(anchor[1], ns, 'Visual', { anchor[2] - 1, anchor[3] - 1 }, { p[2] - 1, p[3] - 1 }, { inclusive = true })
end

local function select_click(count)
  clear_selection()
  anchor = mouse_position()
  if not anchor then return end
  if count > 1 then
    local buf, row, col = unpack(anchor)
    local text = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    local first, last = 1, math.max(1, #text)
    if count == 2 then
      local left = vim.fn.matchstr(text:sub(1, col - 1), [[\k*$]])
      local right = vim.fn.matchstr(text:sub(col), [[^\k*]])
      first, last = col - #left, math.max(col, col + #right - 1)
    end
    anchor[3] = first
    select_to({ buf, row, last, 0 })
  end
  -- Resume ahead of any typing already queued behind the mouse event.
  -- A scheduled startinsert alone would run after those keystrokes.
  api.nvim_feedkeys('i', 'in', false)
  return ''
end

-- Neovim replays a click in Terminal-Normal only if the program didn't
-- handle it. Highlight the drag without switching to Visual mode. Leave
-- mouse-aware programs in charge of their own clicks and wheels.
local wheel
local function on_key(key, typed)
  wheel = key == up and -1 or key == down and 1 or nil
  if key == move then
    if M.command_down and api.nvim_get_mode().mode == 't' then
      local mouse = vim.fn.getmousepos()
      if mouse.winid ~= history and mouse.winid ~= api.nvim_get_current_win() then mouse = { winid = 0 } end
      require('config.link_hover').move(mouse, M.command_down)
    end
    return
  end
  if history and wheel then
    local target = vim.fn.getmousepos().winid
    if target == history or target == api.nvim_get_current_win() then
      scroll(wheel)
      return ''
    end
  end
  if wheel then return end
  if clicks[key] then
    link_pressed = false
    -- Handle a Cmd-click before Neovim replays the press or forwards
    -- it to a mouse-aware job. Leave ordinary clicks and drags alone.
    if M.command_down and api.nvim_get_mode().mode == 't' and M.command_down() then
      local mouse = vim.fn.getmousepos()
      if mouse.winid == history or mouse.winid == api.nvim_get_current_win() then
        if require('config.openlink').cmd_click(mouse) == '' then
          link_pressed = true
          return ''
        end
      end
    end
    if api.nvim_get_mode().mode == 'nt' and vim.b.terminal_job_id then return select_click(clicks[key]) end
    return
  end
  if link_pressed and (drag[key] or release[key]) then
    if release[key] then link_pressed = false end
    return ''
  end
  if typed ~= '' and not drag[key] and not release[key] then note_input() end
  if not anchor and not history then return end
  if key == 'i' and typed == '' and api.nvim_get_mode().mode == 'nt' then return end
  if drag[key] and anchor then
    select_to(mouse_position())
    return ''
  end
  if release[key] and anchor then return '' end
  if typed ~= copy then reset() end
end

function M.copy()
  if tip then
    vim.fn.setreg('+', vim.fn.getregion(anchor, tip), 'v')
  else
    require('config.clipboard').copy_or_warn()
  end
end

function M.setup()
  local group = api.nvim_create_augroup('TerminalInput', { clear = true })
  -- Keep these hooks out of file editing. TermLeave also fires during
  -- mouse gestures, so detach only when we actually leave the window.
  local active
  api.nvim_create_autocmd('TermEnter', {
    group = group,
    callback = function(ev)
      if not vim.b[ev.buf].terminal_job_id or active == ev.buf then return end
      active = ev.buf
      vim.on_key(on_key, ns)
      if vim.paste == paste then vim.paste = paste_input end
    end,
  })
  api.nvim_create_autocmd('ModeChanged', {
    group = group,
    pattern = '*:nt',
    callback = function(ev)
      if not vim.b[ev.buf].terminal_job_id then return end
      if ev.match == 't:nt' and wheel and vim.fn.getmousepos().winid == api.nvim_get_current_win() then
        if wheel == -1 then scroll(-1) end
        api.nvim_feedkeys('i', 'in', false)
      end
      -- Let mappings that switch to code, the tree or another job finish.
      vim.schedule(function()
        if api.nvim_get_current_buf() ~= ev.buf or api.nvim_get_mode().mode ~= 'nt' then return end
        local job = vim.b.terminal_job_id
        if job and vim.fn.jobwait({ job }, 0)[1] == -1 then vim.cmd.startinsert() end
      end)
    end,
  })
  api.nvim_create_autocmd({ 'WinLeave', 'TermClose', 'VimResized' }, {
    group = group,
    callback = function(ev)
      if ev.event == 'VimResized' then return reset() end
      if ev.buf ~= active then return end
      active, wheel = nil, nil
      vim.on_key(nil, ns)
      if vim.paste == paste_input then vim.paste = paste end
      reset()
    end,
  })
end

return M
