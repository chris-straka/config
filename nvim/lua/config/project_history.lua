-- One Neovim per Ghostty tab. mini.visits' default exit-time snapshot
-- loses concurrent changes. Append each change in one O_APPEND write
-- and replay only new records when a process next needs the index.
local visits = require('mini.visits')
local uv = vim.uv
local M = {}
local dir = vim.fn.stdpath('state') .. '/projects'
local file = dir .. '/visits.jsonl'
local bucket = vim.env.HOME
local offset = 0

local function timestamp()
  local sec, usec = uv.gettimeofday()
  return sec + usec / 1e6
end

-- mkdir(..., 'p') can raise E739 if another editor creates a parent.
local function ensure_dir(path)
  if uv.fs_stat(path) then return end
  ensure_dir(vim.fs.dirname(path))
  local ok, err, code = uv.fs_mkdir(path, 448)
  assert(ok or code == 'EEXIST', err)
end

-- Import oldest first. Resolve aliases (including /tmp and macOS case
-- variants) and keep the newest display name for each project.
local function import()
  local legacy = vim.fn.stdpath('data') .. '/project_nvim/project_history'
  local rows, seen = {}, {}
  local function add(path, name)
    if type(path) ~= 'string' or path == '' then return end
    if type(name) ~= 'string' then name = nil end
    path = vim.fs.normalize(path, { expand_env = false })
    path = uv.fs_realpath(path) or path
    if not seen[path] then
      seen[path] = true
      table.insert(rows, { path = path, name = name })
    end
  end
  if vim.fn.filereadable(legacy .. '.json') == 1 then
    local data = vim.json.decode(table.concat(vim.fn.readfile(legacy .. '.json'), '\n'))
    assert(vim.islist(data), 'Invalid project history')
    for i = #data, 1, -1 do
      local row = data[i]
      if type(row) == 'string' then
        add(row)
      elseif type(row) == 'table' then
        add(row.path, row.name)
      end
    end
  end
  if vim.fn.filereadable(legacy) == 1 then
    for _, path in ipairs(vim.fn.readfile(legacy)) do
      add(path)
    end
  end

  local lines, now = {}, os.time()
  for i, row in ipairs(rows) do
    row.time = now - i
    table.insert(lines, 1, vim.json.encode(row))
  end
  -- A hard link publishes a complete seed exactly once, even if two
  -- new tabs start together. Both old history files stay untouched.
  ensure_dir(dir)
  local fd, tmp = uv.fs_mkstemp(file .. '.XXXXXX')
  assert(fd, tmp)
  uv.fs_close(fd)
  local ok, err = pcall(function()
    assert(vim.fn.writefile(lines, tmp) == 0)
    local linked, reason, code = uv.fs_link(tmp, file)
    assert(linked or code == 'EEXIST', reason)
  end)
  uv.fs_unlink(tmp)
  if not ok then error(err) end
end

local function refresh()
  local size = assert(uv.fs_stat(file)).size
  if size == offset then return end
  local fd = assert(uv.fs_open(file, 'r', 0))
  local chunk, err = uv.fs_read(fd, size - offset, offset)
  uv.fs_close(fd)
  assert(chunk, err)
  local changes = {}
  for line in chunk:gmatch('([^\n]*)\n') do
    local ok, row = pcall(vim.json.decode, line)
    if not ok or type(row) ~= 'table' or type(row.path) ~= 'string' or row.path == '' then
      vim.notify_once('Skipped a damaged project history entry in ' .. file, vim.log.levels.WARN)
    elseif row.forget then
      visits.remove_path(row.path, bucket)
      changes[row.path] = nil
    else
      if type(row.time) == 'number' then visits.register_visit(row.path, bucket) end
      local change = changes[row.path] or {}
      if type(row.name) == 'string' then change.name = row.name end
      if type(row.time) == 'number' then change.latest = row.time end
      changes[row.path] = change
    end
  end
  -- register_visit counts visits, but its timestamp is the replay time.
  -- Restore the original ordering, including visits in the same second.
  local index = visits.get_index()
  for path, change in pairs(changes) do
    local entry = (index[bucket] or {})[path]
    if entry then
      entry.latest = change.latest or entry.latest
      entry.name = change.name or entry.name
    end
  end
  visits.set_index(index)
  offset = offset + (chunk:match('.*()\n') or 0)
end

local function append(row)
  local line = vim.json.encode(row) .. '\n'
  local fd = assert(uv.fs_open(file, 'a', 384))
  local written, err = uv.fs_write(fd, line, -1)
  uv.fs_close(fd)
  assert(written == #line, err or 'Incomplete project history write')
  refresh()
end

function M.setup(group)
  visits.setup({ track = { event = '' }, store = { autowrite = false, path = '' } })
  if not uv.fs_stat(file) then import() end
  refresh()
  vim.api.nvim_create_autocmd('FocusGained', { group = group, callback = refresh })
end

function M.visit(path) append({ path = path, time = timestamp() }) end
function M.rename(path, name) append({ path = path, name = name }) end
function M.forget(path) append({ path = path, forget = true }) end

function M.list()
  refresh()
  local entries = visits.get_index()[bucket] or {}
  local paths = visits.list_paths(bucket, {
    filter = function(item) return vim.fn.isdirectory(item.path) == 1 end,
    sort = visits.gen_sort.default({ recency_weight = 1 }),
  })
  return vim.tbl_map(
    function(path) return { path = path, name = entries[path].name or vim.fs.basename(path) } end,
    paths
  )
end

return M
