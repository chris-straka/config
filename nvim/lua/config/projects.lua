-- Track project switches, not each buffer or terminal visit. The tab cwd
-- drives the tree, title, statusline and ToggleTerm's autochdir.
local M = {}
local history = require('config.project_history')
local api = vim.api

-- One group gives precedence to the nearest marker, e.g. a Rust crate
-- inside a larger Git repository.
local markers = {
  {
    '.git',
    '.github',
    '_darcs',
    '.hg',
    '.bzr',
    '.svn',
    'Pipfile',
    'pyproject.toml',
    '.pre-commit-config.yaml',
    '.pre-commit-config.yml',
    '.csproj',
    '.sln',
    '.nvim.lua',
    '.neoconf.json',
    'neoconf.json',
    '.stylua.toml',
    'stylua.toml',
    'package.json',
    'tsconfig.json',
    'bun.lock',
    'bunfig.toml',
    'go.mod',
    'Cargo.toml',
    'Makefile',
  },
}

local marker_set = {}
for _, name in ipairs(markers[1]) do
  marker_set[name] = true
end

-- Check this directory alone. vim.fs.root would also match its parents.
local function has_marker(dir)
  for name in vim.fs.dir(dir) do
    if marker_set[name] then return true end
  end
  return false
end

-- Only scan when the picker opens or refreshes. Look one level inside
-- collections (including Games/_tools, which is itself a repository).
local skip = { node_modules = true, target = true, build = true, dist = true, vendor = true }
function M.list()
  local rows, seen, others = history.list(), {}, {}
  for _, row in ipairs(rows) do
    row.recent = true
    seen[row.path] = true
  end
  local function scan(dir, groups)
    for name, kind in vim.fs.dir(dir) do
      if kind == 'directory' and name:sub(1, 1) ~= '.' and not skip[name] then
        local path = dir .. '/' .. name
        local project = has_marker(path)
        if project and not seen[path] then
          seen[path] = true
          table.insert(others, { path = path, name = name, recent = false })
        end
        if groups and (not project or name == '_tools') then scan(path, false) end
      end
    end
  end
  for _, root in ipairs({ 'SWE', 'Games' }) do
    local dir = vim.uv.fs_realpath(vim.env.HOME .. '/' .. root)
    if dir then scan(dir, true) end
  end
  table.sort(others, function(a, b)
    local x, y = a.name:lower(), b.name:lower()
    if x == y then return a.path < b.path end
    return x < y
  end)
  return vim.list_extend(rows, others)
end

local function remember(dir)
  local path = vim.uv.fs_realpath(dir)
  if not path or path == vim.t.last_project then return end
  history.visit(path)
  vim.t.last_project = path
end

local function follow(dir)
  if not dir then return end
  if vim.fn.getcwd(-1, 0) ~= dir then vim.cmd('tcd ' .. vim.fn.fnameescape(dir)) end
  remember(dir)
end

local function workspace(client)
  local file, dir = vim.t.project_pending, client and client.root_dir
  if file and dir and dir ~= vim.env.HOME and vim.startswith(file, dir .. '/') then
    vim.t.project_pending = nil
    follow(dir)
    return true
  end
end

local function file_enter(ev)
  local buf = ev.buf
  if buf ~= api.nvim_get_current_buf() or not vim.bo[buf].buflisted or vim.bo[buf].buftype ~= '' then return end
  if api.nvim_win_get_config(0).relative ~= '' or vim.wo.previewwindow then return end
  local file = api.nvim_buf_get_name(buf)
  -- A picker can change project while leaving the previous file visible.
  -- Returning from a float to that same file must leave the selection alone.
  if file == '' or file == vim.t.project_file or file:match('^%a[%w+.-]*://') then return end
  vim.t.project_file = file
  local root = vim.fs.root(vim.fs.dirname(file), markers)
  vim.t.project_pending = not root and file or nil
  if root then
    follow(root)
  else
    -- Language servers often finish attaching after BufEnter.
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
      if workspace(client) then break end
    end
  end
end

function M.switch(path)
  if vim.fn.isdirectory(path) == 0 then
    vim.notify('Project directory unavailable: ' .. path, vim.log.levels.WARN)
    return false
  end
  -- Explicitly choosing the same directory also restores a forgotten entry.
  vim.t.project_pending, vim.t.last_project = nil, nil
  require('config.tree').change_root(path)
  remember(path)
  return true
end

function M.setup()
  local group = api.nvim_create_augroup('ProjectVisits', { clear = true })
  history.setup(group)
  api.nvim_create_autocmd('BufEnter', { group = group, nested = true, callback = file_enter })
  api.nvim_create_autocmd('LspAttach', {
    group = group,
    nested = true,
    callback = function(ev)
      if ev.buf == api.nvim_get_current_buf() then workspace(vim.lsp.get_client_by_id(ev.data.client_id)) end
    end,
  })
  api.nvim_create_autocmd('VimEnter', {
    group = group,
    callback = function()
      local path = vim.fn.argc() == 0 and vim.fn.getcwd() or vim.fn.argv(0)
      if vim.fn.isdirectory(path) == 1 then
        local root = vim.fs.root(path, markers)
        if root then remember(root) end
      end
    end,
  })
  -- Explicit directory changes (folder browser and tree keys) retain the
  -- chosen directory, even if it lies below the project root.
  api.nvim_create_autocmd('DirChanged', {
    group = group,
    pattern = 'tabpage',
    callback = function()
      vim.t.project_pending = nil
      local dir = vim.fn.getcwd(-1, 0)
      if vim.fs.root(dir, markers) == dir then remember(dir) end
    end,
  })
end

return M
