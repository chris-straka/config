-- Quokka.js for Python: values appear at the end of each line while you
-- type. It really executes the buffer after every pause, unsaved edits
-- included. One-off files (outside any Python project) start by themselves,
-- inside a macOS sandbox that can read but not write, delete or use the
-- network (scripts/live_readonly.sb). <leader>ol overrides per buffer: off,
-- or on for real with no sandbox.
-- scripts/live_trace.py runs the code and reports the values.
local M = {}

local ns = vim.api.nvim_create_namespace('live_python')
local scripts = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h') .. '/scripts/'
local DEBOUNCE_MS = 250
local BUDGET_S = 2 -- the tracer stops the code itself and reports the line
local KILL_MS = 4000 -- backstop for code the tracer cannot interrupt

---@type table<integer, { timer: uv.uv_timer_t, proc: vim.SystemObj?, seq: integer, group: integer, auto: boolean, blocked: boolean? }>
local active = {}

local PROJECT = { 'pyproject.toml', 'setup.py', 'setup.cfg', 'requirements.txt', 'Pipfile', 'uv.lock', 'manage.py' }

---A file outside any Python project or package. A bare .git does not count:
---Algs is a repo full of one-off files.
function M.is_one_off(file)
  if vim.uv.fs_stat(vim.fs.dirname(file) .. '/__init__.py') then return false end
  return vim.fs.find(PROJECT, { path = vim.fs.dirname(file), upward = true, stop = vim.fs.dirname(vim.env.HOME) })[1]
    == nil
end

-- Colors come from the current theme, softened toward the background so the
-- values read as annotations and the code stays in front.
local function set_colors()
  local function fg(group) return vim.api.nvim_get_hl(0, { name = group, link = false }).fg or 0x9399b2 end
  local bg = vim.api.nvim_get_hl(0, { name = 'Normal', link = false }).bg or 0x1e1e2e
  local function soften(color, keep)
    local out = 0
    for _, shift in ipairs({ 16, 8, 0 }) do
      local a, b = bit.band(bit.rshift(color, shift), 255), bit.band(bit.rshift(bg, shift), 255)
      out = out + bit.lshift(math.floor(a * keep + b * (1 - keep) + 0.5), shift)
    end
    return out
  end
  vim.api.nvim_set_hl(0, 'LiveValue', { fg = soften(fg('Function'), 0.85), italic = true })
  vim.api.nvim_set_hl(0, 'LivePrint', { fg = fg('String') })
  vim.api.nvim_set_hl(0, 'LiveDim', { fg = soften(fg('Comment'), 0.7) })
  vim.api.nvim_set_hl(0, 'LiveError', { fg = fg('DiagnosticError'), italic = true })
  vim.api.nvim_set_hl(0, 'LiveRan', { fg = soften(fg('String'), 0.6) })
  vim.api.nvim_set_hl(0, 'LiveFailed', { fg = fg('DiagnosticError'), bold = true })
end
set_colors()
vim.api.nvim_create_autocmd('ColorScheme', {
  group = vim.api.nvim_create_augroup('LivePythonColors', { clear = true }),
  callback = set_colors,
})

local HL = { value = 'LiveValue', print = 'LivePrint', dim = 'LiveDim', error = 'LiveError' }

local function mark(buf, line, chunks)
  local last = vim.api.nvim_buf_line_count(buf)
  local row = math.max(0, math.min(line, last) - 1)
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
    virt_text = vim.list_extend(
      { { '   ', 'LiveDim' } },
      vim.tbl_map(function(c) return { c[1], HL[c[2]] } end, chunks)
    ),
    virt_text_pos = 'eol',
    hl_mode = 'combine',
  })
end

---Draw one tracer report (nil when it was killed or crashed).
function M.render(buf, report, stderr)
  -- Half-typed code: keep the last good values until it parses again.
  if report and report.syntax and vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if active[buf] then active[buf].blocked = report ~= nil and report.blocked end
  if not report then
    mark(buf, 1, { { stderr ~= '' and stderr or 'live: no result, the code could not be interrupted', 'error' } })
    return
  end
  -- Quokka's green gutter, on the line numbers so no sign column is taken:
  -- green ran, red failed, untouched never ran.
  local last, failed = vim.api.nvim_buf_line_count(buf), report.error and report.error.line
  for _, line in ipairs(report.ran or {}) do
    if line <= last and line ~= failed then
      vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, { number_hl_group = 'LiveRan' })
    end
  end
  for _, item in ipairs(report.lines or {}) do
    mark(buf, item.line, item.chunks)
  end
  if failed then
    local text = '✗ ' .. report.error.text
    if report.blocked then text = '✗ needs write or network access · Space o l runs it for real' end
    mark(buf, failed, { { text, 'error' } })
    if failed <= last then
      vim.api.nvim_buf_set_extmark(buf, ns, failed - 1, 0, { number_hl_group = 'LiveFailed', priority = 5000 })
    end
  end
end

-- The run and everything it started (the tracer leads its own session).
local function kill(proc)
  pcall(proc.kill, proc, 'sigkill')
  pcall(vim.uv.kill, -proc.pid, 'sigkill')
end

function M.run(buf)
  local state = active[buf]
  if not state then return end
  if state.proc then kill(state.proc) end
  state.seq = state.seq + 1
  local seq = state.seq
  local file = vim.api.nvim_buf_get_name(buf)
  if file == '' then file = vim.fn.getcwd() .. '/untitled.py' end
  local lcdir = require('config.runner').leetcode_dir(file)
  local dir = vim.fn.fnamemodify(file, ':h')
  local cmd = { 'python3', '-B', scripts .. 'live_trace.py', file, tostring(BUDGET_S) }
  if state.auto then
    cmd = vim.list_extend({ '/usr/bin/sandbox-exec', '-f', scripts .. 'live_readonly.sb' }, cmd)
    cmd[#cmd + 1] = 'auto'
  end
  local ok, proc
  ok, proc = pcall(vim.system, cmd, {
    stdin = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n',
    cwd = vim.fn.isdirectory(dir) == 1 and dir or nil,
    env = lcdir and { PYTHONPATH = lcdir } or nil,
    timeout = KILL_MS,
    text = true,
  }, function(res)
    vim.schedule(function()
      if ok then kill(proc) end -- background children the code left behind
      -- A newer run, or live mode turned off, makes this result stale.
      if active[buf] ~= state or state.seq ~= seq or not vim.api.nvim_buf_is_valid(buf) then return end
      state.proc = nil
      local decoded, report = pcall(vim.json.decode, res.stdout or '', { luanil = { object = true } })
      local lines = vim.split(vim.trim(res.stderr or ''), '\n')
      M.render(buf, decoded and report or nil, lines[#lines])
    end)
  end)
  if ok then
    state.proc = proc
  else
    M.render(buf, nil, 'live: could not start python3')
  end
end

function M.stop(buf)
  local state = active[buf]
  if not state then return end
  active[buf] = nil
  state.timer:stop()
  state.timer:close()
  if state.proc then kill(state.proc) end
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
end

---@param auto boolean? started by itself, so it runs in the read-only sandbox
function M.start(buf, auto)
  if active[buf] then return end
  local state = {
    auto = auto or false,
    timer = assert(vim.uv.new_timer()),
    seq = 0,
    group = vim.api.nvim_create_augroup('LivePython' .. buf, { clear = true }),
  }
  active[buf] = state
  vim.api.nvim_create_autocmd(
    { 'TextChanged', 'TextChangedI', 'TextChangedP', 'InsertLeave', 'FileChangedShellPost' },
    {
      group = state.group,
      buffer = buf,
      callback = function()
        state.timer:start(DEBOUNCE_MS, 0, vim.schedule_wrap(function() M.run(buf) end))
      end,
    }
  )
  vim.api.nvim_create_autocmd({ 'BufUnload', 'BufWipeout' }, {
    group = state.group,
    buffer = buf,
    callback = function() M.stop(buf) end,
  })
  M.run(buf)
end

---Entering a Python buffer: start if it is a one-off, unless <leader>ol
---already decided for this buffer (vim.b.live_python).
function M.auto(buf)
  if active[buf] or vim.b[buf].live_python == false then return end
  if vim.bo[buf].filetype ~= 'python' or vim.bo[buf].buftype ~= '' or vim.wo.diff then return end
  if vim.b[buf].live_python then return M.start(buf) end
  local file = vim.api.nvim_buf_get_name(buf)
  if vim.fn.executable('/usr/bin/sandbox-exec') == 0 then return end
  if file:sub(1, 1) == '/' and M.is_one_off(file) then M.start(buf, true) end
end

function M.toggle()
  local buf = vim.api.nvim_get_current_buf()
  -- The sandbox stopped it: here the key means "run it for real", not "off".
  if active[buf] and active[buf].blocked then M.stop(buf) end
  if active[buf] then
    M.stop(buf)
    vim.b[buf].live_python = false
    vim.notify('Live values off')
  elseif vim.bo[buf].filetype ~= 'python' then
    vim.notify('Live values only work in Python files', vim.log.levels.WARN)
  else
    vim.b[buf].live_python = true
    M.start(buf)
    vim.notify('Live values on: runs for real as you type')
  end
end

M.ns = ns
return M
