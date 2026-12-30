-- General editing, motion, and UI maps (one of the keymaps/* modules; load
-- order is set by init.lua in this directory). This file owns everyday code
-- editing, window navigation, undo/clipboard, folding, formatting, link
-- opening, and the mouse-hover docs. Workspace navigation (tree, finders,
-- sessions, runner) lives in workspace.lua; terminals and floats in
-- terminal.lua.
local map = vim.keymap.set
local opts = { noremap = true, silent = true }

-- Space is ONLY the leader now (it used to toggle the tree, which made every
-- Space press wait timeoutlen and feel laggy). The tree lives on Cmd+E,
-- Alt+E and <leader>e instead.
map('n', 'n', 'nzz', opts)
map('n', 'N', 'Nzz', opts)
map('v', '<', '<gv', opts)
map('v', '>', '>gv', opts)
map('n', '<TAB>', ':bnext<CR>', opts)
map('n', '<S-TAB>', ':bprevious<CR>', opts)
map('n', '<ESC>', ':nohlsearch<Bar>:echo<CR>', opts)
map('v', 'p', '"_dP', opts)
map('c', 'w!!', "execute 'write !sudo tee % >/dev/null' <bar> edit!", opts)

-- move lines up/down. [e / ]e works in every Mac terminal (no Option-as-Alt
-- needed, unlike Alt-Up/Down). Visual J/K left alone: J joins lines.
map('n', '[e', ':m .-2<CR>==', { noremap = true, silent = true, desc = 'Move line up' })
map('n', ']e', ':m .+1<CR>==', { noremap = true, silent = true, desc = 'Move line down' })
map('v', '[e', ":m '<-2<CR>gv=gv", { noremap = true, silent = true, desc = 'Move selection up' })
map('v', ']e', ":m '>+1<CR>gv=gv", { noremap = true, silent = true, desc = 'Move selection down' })

-- window navigation (old ',' prefix kept via whichkey, plus Alt-hjkl)
map('n', ',', '<C-w>', opts)
-- <Cmd>wincmd, not <C-w>: in insert and terminal mode <C-w> deletes the
-- previous word (the shell got ^W), so Alt+H ate a word instead of moving.
-- Insert leaves insert first, or the mode follows the cursor into the
-- tree or another file.
for key, dir in pairs({ h = 'h', j = 'j', k = 'k', l = 'l' }) do
  local cmd = '<Cmd>wincmd ' .. dir .. '<CR>'
  -- <A-k> skips normal mode: splits go unused, so normal Alt+K sends a
  -- whole-file @ref instead (workspace.lua); terminal/insert keep nav.
  if key ~= 'k' then map('n', '<A-' .. key .. '>', cmd, opts) end
  map('t', '<A-' .. key .. '>', cmd, opts)
  map('i', '<A-' .. key .. '>', '<Esc>' .. cmd, opts)
end

-- Alt+Right intentionally left unmapped in terminal modes: Ghostty sends it
-- as Esc+f, which the shell reads as word-forward (VSCode behavior). It used
-- to toggle the float here, which is why Option+Right "closed" terminals.
-- In normal buffers the same keys would stall on find-char, so hop instead
-- (mirrors the free Esc+b word-back on Alt+Left).
map('n', '<A-f>', 'w', { noremap = true, silent = true, desc = 'Word forward' })

-- Option+Delete in insert mode deletes the previous word (macOS parity,
-- rename prompts included). Arrives as CSI-u <M-BS> via the alt+backspace
-- bind in shared-keybinds.conf; without it Ghostty's Esc+Backspace default
-- drops to Normal mode first.
map('i', '<M-BS>', '<C-w>', { noremap = true, silent = true, desc = 'Delete word backward' })

-- gx opens the thing under the cursor: a Markdown file link like
-- [label](/abs/path:12) (or a bare path) opens in a new buffer at that
-- line; a URL opens in the browser (cursor need only share its line).
-- Replaces netrw's gx, which only handled URLs.
map(
  'n',
  'gx',
  function() require('config.openlink').open() end,
  { noremap = true, silent = true, desc = 'Open link under cursor' }
)

-- Ghostty's mouse reports lose the Command bit. Check the local Mac's
-- modifier flags on clicks and while the pointer is over a link or symbol.
local command_down
if jit and jit.os == 'OSX' and vim.env.TERM_PROGRAM == 'ghostty' and not vim.env.SSH_CONNECTION then
  local ffi = require('ffi')
  ffi.cdef('uint64_t CGEventSourceFlagsState(int32_t stateID);')
  local cg = ffi.load('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics')
  local session, command = 0, 0x100000 -- kCGEventSourceStateCombinedSessionState, kCGEventFlagMaskCommand
  command_down = function() return bit.band(cg.CGEventSourceFlagsState(session), command) ~= 0 end
  require('config.terminal_input').command_down = command_down
  map({ 'n', 'i', 'x' }, '<LeftMouse>', function()
    if not command_down() then return '<LeftMouse>' end
    return require('config.openlink').cmd_click(vim.fn.getmousepos())
  end, { expr = true, silent = true, desc = 'Cmd-click to open link or jump to definition' })
end

-- Keep normal-mode LSP tooltips unless Command is highlighting a link.
map(command_down and { 'n', 'i', 'x' } or 'n', '<MouseMove>', function()
  if command_down and require('config.link_hover').move(vim.fn.getmousepos(), command_down) then return end
  if vim.fn.mode() == 'n' then require('config.mouse_hover').on_mouse_move() end
end, { silent = true, desc = 'Hover docs and Cmd-link underline' })

-- Right-click menu without the hover fight: parking on the popup
-- would otherwise schedule hover docs, whose float lands on the menu
-- and dismisses it. Hold hover briefly, keep click-to-position, then
-- show the stock menu. <leader>I below is the keyboard way in.
map({ 'n', 'v' }, '<RightMouse>', function()
  require('config.mouse_hover').hold(3000)
  local mouse = vim.fn.getmousepos()
  if mouse.winid ~= 0 and mouse.line > 0 then
    pcall(vim.api.nvim_set_current_win, mouse.winid)
    pcall(vim.api.nvim_win_set_cursor, mouse.winid, { mouse.line, math.max(0, mouse.column - 1) })
  end
  vim.cmd('popup PopUp')
end, { noremap = true, silent = true, desc = 'Right-click menu (hover-safe)' })

-- Inspect symbol under cursor (the popup menu's Inspect entry
-- without the mouse).
map('n', '<leader>I', '<cmd>Inspect<CR>', { noremap = true, silent = true, desc = 'Inspect symbol' })

-- VSCode-style folding: Cmd+Opt+[ folds, Cmd+Opt+] unfolds (folds come from
-- the treesitter grammar, see options.lua). `za` still toggles, `zM`/`zR`
-- close/open everything.
map({ 'n', 'v' }, '<D-M-[>', 'zc', { noremap = true, silent = true, desc = 'Fold' })
map({ 'n', 'v' }, '<D-M-]>', 'zo', { noremap = true, silent = true, desc = 'Unfold' })
map('i', '<D-M-[>', '<cmd>normal! zc<cr>', { noremap = true, silent = true, desc = 'Fold' })
map('i', '<D-M-]>', '<cmd>normal! zo<cr>', { noremap = true, silent = true, desc = 'Unfold' })

-- Shift+Alt+F: format the buffer (VSCode format-document). From a visual
-- selection it formats just that — conform reads the range itself. Same
-- engine as format-on-save (conform table, LSP fallback, 1s timeout).
-- Insert mode included: formatting prose mid-sentence is the common case
-- and conform keeps you in insert. <leader>cf is the same action for
-- terminals where Alt+Shift combos never arrive.
local function format_buffer()
  local ok_lazy, lazy = pcall(require, 'lazy')
  if ok_lazy then pcall(lazy.load, { plugins = { 'conform.nvim' } }) end
  require('conform').format({ lsp_fallback = true, timeout_ms = 1000 })
end
map({ 'n', 'v' }, '<A-S-f>', format_buffer, { noremap = true, silent = true, desc = 'Format code' })
map('i', '<A-S-f>', format_buffer, { noremap = true, silent = true, desc = 'Format code' })
map({ 'n', 'v' }, '<leader>cf', format_buffer, { noremap = true, silent = true, desc = 'Format code' })

-- <leader>ym: copy the last message (warning, error, LSP notice) to the
-- system clipboard. The :messages history can't be yanked with visual
-- mode, so this skips the scratch-buffer dance entirely.
map('n', '<leader>ym', function()
  local out = vim.api.nvim_exec2('messages', { output = true }).output or ''
  local lines = vim.tbl_filter(function(l) return l ~= '' end, vim.split(out, '\n'))
  local last = lines[#lines] or ''
  vim.fn.setreg('+', last)
  vim.notify('Copied: ' .. last)
end, { noremap = true, silent = true, desc = 'Copy last message' })

-- <leader>yp: show the current file's full path and copy it to the
-- system clipboard. For moments like K-hover showing a definition's
-- absolute path while the statusline only shows parent + file.
map('n', '<leader>yp', function()
  local path = vim.api.nvim_buf_get_name(0)
  if path == '' then
    vim.notify('no file path — buffer is unnamed', vim.log.levels.WARN)
    return
  end
  vim.fn.setreg('+', path)
  vim.notify('Copied: ' .. path)
end, { noremap = true, silent = true, desc = 'Copy full file path' })

-- <leader>yd: copy the cursor line's first diagnostic (lint warning,
-- type error) to the system clipboard. Hover floats can't be yanked,
-- and <leader>ym only sees :messages — this reads vim.diagnostic.
map('n', '<leader>yd', function()
  local d = vim.diagnostic.get(0, { lnum = vim.fn.line('.') - 1 })[1]
  if not d then
    vim.notify('no diagnostic on this line', vim.log.levels.WARN)
    return
  end
  local text = string.format('%s:%d: %s [%s]', vim.fn.expand('%:t'), d.lnum + 1, d.message, d.code or d.source or '?')
  vim.fn.setreg('+', text)
  vim.notify('Copied: ' .. text)
end, { noremap = true, silent = true, desc = 'Copy diagnostic' })

-- Cmd+Shift+Z: redo (VSCode redo). u undoes, this re-applies.
map({ 'n', 'i' }, '<D-S-z>', '<cmd>redo<cr>', { noremap = true, silent = true, desc = 'Redo' })

-- Ctrl+Z: disabled. Vim's default suspends Neovim (SIGTSTP), but the
-- Spotlight/Ghostty launcher runs `exec nvim` with no shell underneath,
-- so suspend strands the window with nothing to `fg` back to. Terminal
-- mode is left alone on purpose so Ctrl+Z still reaches shell jobs
-- inside :terminal floats.
map({ 'n', 'v', 'i' }, '<C-z>', '<Nop>', { noremap = true, silent = true, desc = 'Disable suspend' })
-- Cmd+Z: undo (VSCode undo). Kept out of terminal mode on purpose so it
-- still reaches the shell job. Visual uses <Esc>u because bare
-- u there means lowercase, not undo.
map('n', '<D-z>', 'u', { noremap = true, silent = true, desc = 'Undo' })
map('i', '<D-z>', '<C-o>u', { noremap = true, silent = true, desc = 'Undo' })
map('v', '<D-z>', '<Esc>u', { noremap = true, silent = true, desc = 'Undo' })

-- Inlay hints (VSCode inferred types / parameter names): on by default
-- wherever the server supports them (see lsp.lua), this toggles them for
-- the current buffer.
map('n', '<leader>uh', function()
  local buf = vim.api.nvim_get_current_buf()
  vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = buf }), { bufnr = buf })
end, { noremap = true, silent = true, desc = 'Inlay hints on/off' })

-- Cmd+C copies the visual selection (VSCode habit). Plain `y` already
-- reaches the system clipboard (clipboard=unnamedplus); this binds the
-- familiar key. Yank is not a modification, so it works in read-only
-- buffers too (terminal floats, tree, prompts) — edits there fail with
-- E21 'modifiable is off', which is the error you get when a keystroke
-- tries to change a buffer Neovim marked read-only. Needs the matching
-- Ghostty bind (super+c -> <D-c>); without it the emulator eats Cmd+C.
map('v', '<D-c>', '"+y', { noremap = true, silent = true, desc = 'Copy selection' })

-- Cmd+C with no live selection copies the last visual selection in this
-- buffer (a just-released mouse drag) or warns when there is nothing
-- nvim-side to copy — see config/clipboard.lua. Without this, Ghostty's
-- forwarded Cmd+C silently no-ops in normal mode while the clipboard keeps
-- stale content, which pastes as a "half showed up" mystery. The warning
-- names Shift+Cmd+C, the emulator-side copy for Option-drag selections.
map({ 'n', 'i' }, '<D-c>', function() require('config.clipboard').copy_or_warn() end, {
  noremap = true,
  silent = true,
  desc = 'Copy last selection',
})

-- Cmd+/ toggles comments (VSCode habit). Normal mode replays gcc,
-- visual replays gc — both are mini.comment's own maps, so remap stays
-- on for these two. Needs the matching Ghostty bind (super+/ -> <D-/>);
-- without it the key never reaches nvim.
map('n', '<D-/>', 'gcc', { remap = true, silent = true, desc = 'Toggle comment line' })
map('v', '<D-/>', 'gc', { remap = true, silent = true, desc = 'Toggle comment selection' })
map('i', '<D-/>', '<C-o>gcc', { remap = true, silent = true, desc = 'Toggle comment line' })
