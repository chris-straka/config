-- Open the file link under the cursor in a new buffer.
-- Chat/terminal pastes arrive as Markdown links ([label](/abs/path:12))
-- or bare paths; gx jumps straight to them instead of making you
-- retype the path. Relative links first try the current file's dir, then
-- the repo root (for repo-relative references like {@code docs/DESIGN.md}
-- inside a nested source file). URLs keep their old gx behavior (browser).
local M = {}

-- Split a trailing :line (gx convention) or @file#line / @file#l1-l2
-- (Option+K refs) off a link destination. Ranges land on the first
-- line. Returns path, lnum.
---@param dest string
---@return string, integer?
local function split_line(dest)
  local path, lnum = dest:match('^(.-):(%d+)$')
  if path then return path, tonumber(lnum) end
  if dest:sub(1, 1) == '@' then
    local ref, first = dest:match('^@([^#]+)#(%d+)')
    if ref then return ref, tonumber(first) end
    return dest:sub(2), nil
  end
  return dest, nil
end

-- Expand ~ and bare relative paths against base (the current file's dir).
---@param path string
---@param base string
---@return string
local function expand_path(path, base)
  if path:sub(1, 1) == '~' then return vim.fn.expand(path) end
  if path:sub(1, 1) == '/' then return path end
  return base .. '/' .. path
end

-- The destination as written, for the repo-root fallback (nil when the
-- destination was already absolute). Pure.
---@param dest string
---@return string?
local function relative_dest(dest)
  if dest:sub(1, 1) == '/' or dest:sub(1, 1) == '~' then return nil end
  return dest
end

-- Line fallback: the first bare URL anywhere on the line. URL-only —
-- file jumps stay cursor-precise so gx on prose never opens a stray
-- path. Pure.
---@param line string
---@return table?
function M.line_url(line)
  local url = line:match('https?://%S+')
  if url == nil then return nil end
  url = url:gsub('[%.,;:!?%)}]+$', '')
  return { url = url }
end

-- Destination and inclusive byte range. Hover and clicks use this exact
-- span, even when gx would find another URL elsewhere on the line.
local function destination_at(line, col)
  if col < 1 or col > #line then return nil end
  -- Markdown links: [label](dest), dest may carry :line.
  local pos = 1
  while true do
    local ls, le = line:find('%b[]', pos)
    if not ls then break end
    local ps, pe = line:find('%b()', le + 1)
    if not ps or ps ~= le + 1 then
      pos = le + 1
    else
      if ls <= col and col <= pe then
        local dest = line:sub(ps + 1, pe - 1)
        dest = dest:match('^<(.*)>$') or dest
        local label = line:sub(ls + 1, le - 1)
        return dest, ls, pe, label ~= dest
      end
      pos = pe + 1
    end
  end
  -- Bare path token under the cursor (no spaces, brackets, or quotes).
  local token = '[^%s%[%]()\'"<>]'
  if not line:sub(col, col):match(token) then return nil end
  local s, e = col, col
  while s > 1 and line:sub(s - 1, s - 1):match(token) do
    s = s - 1
  end
  while e < #line and line:sub(e + 1, e + 1):match(token) do
    e = e + 1
  end
  local tok = line:sub(s, e):gsub('[%.,;:!?%)}]+$', '')
  if col >= s + #tok then return nil end
  if tok:find('/', 1, true) or tok:match('%.[%w]+') then return tok, s, s + #tok - 1 end
end

---@param line string
---@param col integer 1-based cursor column
---@param base string directory for relative paths
---@return table?
function M.extract(line, col, base)
  local dest = destination_at(line, col)
  if not dest then return M.line_url(line) end
  if dest:match('^https?://') then return { url = dest } end
  local path, lnum = split_line(dest)
  return { file = expand_path(path, base), rel = relative_dest(path), lnum = lnum }
end

local function open_url(url)
  vim.notify('Opening ' .. url, vim.log.levels.INFO)
  vim.ui.open(url)
end

-- Check local syntax and attached clients only. Send a definition request
-- on click, never for each word the mouse passes over.
local function symbol_at(buf, line, row, col)
  if vim.bo[buf].buftype ~= '' then return end
  if not next(vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/definition' })) then return end
  -- A keyword spanning this byte column, including non-ASCII identifiers.
  local word, first, last = unpack(vim.fn.matchstrpos(line, [[\<\k*\%]] .. col .. [[c\k\+]]))
  if word == '' or word:match('^%d') then return end
  local ts = vim.treesitter
  local captures = ts.get_captures and ts.get_captures(buf, { row - 1, col - 1 })
    or ts.get_captures_at_pos(buf, row - 1, col - 1)
  for _, item in ipairs(captures) do
    local kind = item.capture:match('^[^.]+')
    if kind == 'comment' or kind == 'string' or kind == 'keyword' then return end
  end
  return { first = first + 1, last = last }
end

-- Hover and click share the same byte range in the pointed window.
-- A URL in code wins over the language server.
function M.target_at(mouse)
  if mouse.winid == 0 or mouse.line == 0 then return end
  local win = vim.fn.getwininfo(mouse.winid)[1]
  if not win or mouse.wincol <= win.textoff then return end
  local line = vim.api.nvim_buf_get_lines(win.bufnr, mouse.line - 1, mouse.line, false)[1] or ''
  if mouse.column < 1 or mouse.column > #line then return end
  if line:find('http', 1, true) then
    local dest, first, last, labeled = destination_at(line, mouse.column)
    if dest and dest:match('^https?://') then
      return { url = dest, first = first, last = last, preview = labeled and dest or nil }
    end
  end
  return symbol_at(win.bufnr, line, mouse.line, mouse.column)
end

-- Open outside the expression mapping's text lock.
function M.cmd_click(mouse)
  local target = M.target_at(mouse)
  if not target then return '<LeftMouse>' end
  if not target.url then
    -- Let the native click position the cursor in the right split before gd.
    return '<LeftMouse><Cmd>lua vim.lsp.buf.definition()<CR>'
  end
  vim.schedule(function() open_url(target.url) end)
  return ''
end

-- Repo root for the fallback (nil outside a repo). Impure: shells to git.
---@param dir string
---@return string?
function M.git_root(dir)
  local out = vim.fn.systemlist('git -C ' .. vim.fn.shellescape(dir) .. ' rev-parse --show-toplevel')
  if vim.v.shell_error ~= 0 or out[1] == nil or out[1] == '' then return nil end
  return out[1]
end

-- Impure: open whatever extract found (new buffer, cursor on the line).
function M.open()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local base = vim.fn.expand('%:p:h')
  if base == '' then base = vim.fn.getcwd() end
  local target = M.extract(line, col, base)
  if target == nil then
    vim.notify('No file link under cursor', vim.log.levels.WARN)
    return
  end
  if target.url then
    -- Confirm the handoff: a URL leaves nvim silently, so a dead
    -- browser/open association would otherwise read as "gx does
    -- nothing".
    open_url(target.url)
    return
  end
  if vim.fn.filereadable(target.file) ~= 1 and vim.fn.isdirectory(target.file) ~= 1 then
    -- Repo-relative reference (e.g. {@code docs/DESIGN.md} from a nested
    -- file): retry at the repo root before giving up.
    if target.rel ~= nil then
      local root = M.git_root(base)
      if root ~= nil then
        local alt = root .. '/' .. target.rel
        if vim.fn.filereadable(alt) == 1 or vim.fn.isdirectory(alt) == 1 then target.file = alt end
      end
    end
  end
  if vim.fn.filereadable(target.file) ~= 1 and vim.fn.isdirectory(target.file) ~= 1 then
    vim.notify('Not found: ' .. target.file, vim.log.levels.WARN)
    return
  end
  -- PDFs open in Zathura (see config/pdf.lua), not as binary in a buffer.
  if target.file:lower():match('%.pdf$') then
    require('config.pdf').open(target.file)
    return
  end
  vim.cmd('edit ' .. vim.fn.fnameescape(target.file))
  if target.lnum then pcall(vim.api.nvim_win_set_cursor, 0, { target.lnum, 0 }) end
end

return M
