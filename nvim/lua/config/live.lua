-- Quokka.js for Python: values appear at the end of each line while you
-- type. <leader>ol toggles it per buffer. It is opt-in because it really
-- executes the buffer after every pause, unsaved edits included.
-- scripts/live_trace.py runs the code and reports the values.
local M = {}

local ns = vim.api.nvim_create_namespace('live_python')
local tracer = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h') .. '/scripts/live_trace.py'
local DEBOUNCE_MS = 250
local BUDGET_S = 2 -- the tracer stops the code itself and reports the line
local KILL_MS = 4000 -- backstop for code the tracer cannot interrupt

---@type table<integer, { timer: uv.uv_timer_t, proc: vim.SystemObj?, seq: integer, group: integer }>
local active = {}

local function mark(buf, line, text, hl)
  local last = vim.api.nvim_buf_line_count(buf)
  local row = math.max(0, math.min(line, last) - 1)
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
    virt_text = { { '  ' .. text, hl } },
    virt_text_pos = 'eol',
    hl_mode = 'combine',
  })
end

---Draw one tracer report (nil when it was killed or crashed).
function M.render(buf, report, stderr)
  -- Half-typed code: keep the last good values until it parses again.
  if report and report.syntax and vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not report then
    mark(buf, 1, stderr ~= '' and stderr or 'live: no result, the code could not be interrupted', 'DiagnosticError')
    return
  end
  for _, item in ipairs(report.lines or {}) do
    mark(buf, item.line, item.text, 'DiagnosticHint')
  end
  if report.error then mark(buf, report.error.line, report.error.text, 'DiagnosticError') end
end

function M.run(buf)
  local state = active[buf]
  if not state then return end
  if state.proc then state.proc:kill('sigkill') end
  state.seq = state.seq + 1
  local seq = state.seq
  local file = vim.api.nvim_buf_get_name(buf)
  if file == '' then file = vim.fn.getcwd() .. '/untitled.py' end
  local lcdir = require('config.runner').leetcode_dir(file)
  local dir = vim.fn.fnamemodify(file, ':h')
  local ok, proc = pcall(vim.system, { 'python3', '-B', tracer, file, tostring(BUDGET_S) }, {
    stdin = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n',
    cwd = vim.fn.isdirectory(dir) == 1 and dir or nil,
    env = lcdir and { PYTHONPATH = lcdir } or nil,
    timeout = KILL_MS,
    text = true,
  }, function(res)
    vim.schedule(function()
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
  if state.proc then state.proc:kill('sigkill') end
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
end

function M.start(buf)
  if active[buf] then return end
  local state = {
    timer = assert(vim.uv.new_timer()),
    seq = 0,
    group = vim.api.nvim_create_augroup('LivePython' .. buf, { clear = true }),
  }
  active[buf] = state
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'TextChangedP', 'InsertLeave' }, {
    group = state.group,
    buffer = buf,
    callback = function()
      state.timer:start(DEBOUNCE_MS, 0, vim.schedule_wrap(function() M.run(buf) end))
    end,
  })
  vim.api.nvim_create_autocmd({ 'BufUnload', 'BufWipeout' }, {
    group = state.group,
    buffer = buf,
    callback = function() M.stop(buf) end,
  })
  M.run(buf)
end

function M.toggle()
  local buf = vim.api.nvim_get_current_buf()
  if active[buf] then
    M.stop(buf)
    vim.notify('Live values off')
  elseif vim.bo[buf].filetype ~= 'python' then
    vim.notify('Live values only work in Python files', vim.log.levels.WARN)
  else
    M.start(buf)
    vim.notify('Live values on: runs as you type')
  end
end

M.ns = ns
return M
