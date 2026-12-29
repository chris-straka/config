-- nvim --headless --noplugin -l ~/.config/nvim/tests/projects.lua
-- Two editors share an isolated history. Neither uses the user's state.
local dir = vim.fn.resolve(vim.fn.tempname())
local runtime = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local mini = vim.fn.stdpath('data') .. '/lazy/mini.nvim'
local old = dir .. '/data/nvim/project_nvim/project_history'
local a, c = dir .. '/Games/repo', dir .. '/SWE/app'
local b = a .. '/rust crate'
local jobs = {}

local function start()
  local id = vim.fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-i', 'NONE', '-u', 'NONE' }, {
    rpc = true,
    cwd = dir,
    env = { HOME = dir, XDG_DATA_HOME = dir .. '/data', XDG_STATE_HOME = dir .. '/state' },
  })
  assert(id > 0)
  jobs[id] = true
  vim.rpcrequest(id, 'nvim_exec_lua', 'vim.opt.rtp:prepend({...})', { runtime, mini })
  return id
end
local function stop(id)
  vim.rpcnotify(id, 'nvim_command', 'qa!')
  assert(vim.fn.jobwait({ id }, 5000)[1] == 0)
  jobs[id] = nil
end
local function run(id, code, ...)
  return vim.rpcrequest(id, 'nvim_exec_lua', "local h=require('config.project_history'); " .. code, { ... })
end
local function list(id) return run(id, 'return h.list()') end
local function projects(id) return run(id, "return require('config.projects').list()") end

local function test()
  for path, marker in pairs({ [a] = '.git', [b] = 'Cargo.toml', [c] = 'package.json' }) do
    vim.fn.mkdir(path .. '/src', 'p')
    vim.fn.writefile({}, path .. '/' .. marker)
    vim.fn.writefile({ 'sample' }, path .. '/src/test.txt')
  end
  vim.fn.mkdir(vim.fs.dirname(old), 'p')
  local data = vim.json.encode({ { name = 'First', path = a }, { name = 'Offline', path = dir .. '/missing' } })
  vim.fn.writefile({ data }, old .. '.json')
  vim.fn.writefile({ a .. '/' }, old)
  local one, two = start(), start()
  for _, id in ipairs({ one, two }) do
    vim.rpcnotify(
      id,
      'nvim_exec_lua',
      "local ok, err = pcall(require('config.projects').setup); _G.setup_err = not ok and err or nil",
      {}
    )
  end
  for _, id in ipairs({ one, two }) do
    local error_msg = run(id, 'return _G.setup_err')
    assert(error_msg == vim.NIL, error_msg)
    local initial = list(id)
    assert(#initial == 1 and initial[1].path == a and initial[1].name == 'First', 'import or alias deduplication')
  end

  local tools, tool = dir .. '/Games/_tools', dir .. '/Games/_tools/Zephyr'
  for _, path in ipairs({ tools, tool, dir .. '/SWE/yt/app', dir .. '/SWE/.hidden', dir .. '/Games/target/cache' }) do
    vim.fn.mkdir(path .. '/.git', 'p')
  end
  local rows = projects(one)
  assert(rows[1].recent and rows[1].name == 'First', 'recent project keeps its label')
  local paths = vim.tbl_map(function(row) return row.path end, rows)
  assert(
    vim.deep_equal(paths, { a, tools, c, dir .. '/SWE/yt/app', tool }),
    'only show project roots, then sort by name and path'
  )
  assert(not rows[2].recent and #list(two) == 1, 'discovery does not create visits')
  local edit = "vim.cmd.edit(vim.fn.fnameescape((...) .. '/src/test.txt')); return vim.fn.getcwd(-1,0)"
  assert(run(one, edit, b) == b, 'nearest Cargo root')
  assert(list(two)[1].path == b, 'new project visible before first editor quits')
  local cd = run(two, edit, c)
  assert(cd == c and list(one)[1].path == c, 'bidirectional history ' .. cd .. ' entries: ' .. vim.inspect(list(one)))
  assert(run(one, 'return vim.fn.getcwd(-1,0)') == b, 'independent project roots')
  assert(run(one, 'return vim.fn.getcwd(-1,-1)') == dir, 'global cwd unchanged')
  run(one, "h.rename(..., 'Shared label')", c)
  assert(list(two)[1].name == 'Shared label')
  rows = projects(two)
  assert(#rows == 6 and rows[1].recent and rows[1].name == 'Shared label' and rows[2].path == b, 'promotion and dedup')
  run(two, 'h.forget(...)', a)
  assert(#list(one) == 2 and vim.fn.isdirectory(a) == 1, 'forget only changes history')
  rows = projects(one)
  assert(#rows == 6 and rows[5].path == a and not rows[5].recent, 'forgotten root still discoverable')

  -- A shared project must keep both counts, even with interleaved writes.
  for _, id in ipairs({ one, two }) do
    vim.rpcnotify(id, 'nvim_exec_lua', "for _=1,25 do require('config.project_history').visit(...) end", { b })
  end
  local count = 'h.list(); return MiniVisits.get_index()[vim.env.HOME][(...)].count'
  list(one)
  list(two)
  assert(run(one, count, b) == 51 and run(two, count, b) == 51, 'lost concurrent visit')
  stop(two)
  stop(one)
  local next_session = start()
  run(next_session, "require('config.projects').setup()")
  assert(#list(next_session) == 2 and run(next_session, count, b) == 51, 'exit order or duplicate import')
  assert(vim.fn.readfile(old .. '.json')[1] == data and vim.fn.readfile(old)[1] == a .. '/')
  stop(next_session)
end

local ok, err = xpcall(test, debug.traceback)
for id in pairs(jobs) do
  vim.fn.jobstop(id)
end
vim.fn.delete(dir, 'rf')
assert(ok, err)
print('Project migration, discovery, tab roots, concurrent history and restart passed')
