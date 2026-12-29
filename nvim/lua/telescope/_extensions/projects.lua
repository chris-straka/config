-- Preserve :Telescope projects, Ctrl+R and Space fp with mini.visits.
local telescope = require('telescope')
local actions = require('telescope.actions')
local pickers = require('telescope.pickers')
local state = require('telescope.actions.state')
local history = require('config.project_history')
local roots = require('config.projects')

local function finder()
  local rows = roots.list()
  -- Like Open Recent, start on the previous project if we're already in
  -- the first one. Never preselect an unvisited project over a recent one.
  local previous = rows[2] and rows[2].recent and rows[1].path == vim.uv.fs_realpath(vim.fn.getcwd(-1, 0))
  local entries = require('telescope.finders').new_table({
    results = rows,
    entry_maker = function(row)
      local path = vim.fn.fnamemodify(row.path, ':~')
      return {
        value = row.path,
        name = row.name,
        recent = row.recent,
        ordinal = row.name .. ' ' .. path,
        display = row.name .. '  ' .. path .. (row.recent and '' or '  [on disk]'),
      }
    end,
  })
  return entries, previous and 2 or 1
end

local function sorter(opts)
  local fuzzy = require('telescope.config').values.generic_sorter(opts)
  local score = fuzzy.scoring_function
  function fuzzy:scoring_function(prompt, line, entry)
    if prompt == '' then return entry.index end
    local rank = score(self, prompt, line, entry)
    if rank < 0 then return rank end
    -- Lower is better. Keep fuzzy ranking within each group.
    return (entry.recent and 0 or 1) + rank / (1 + rank)
  end
  return fuzzy
end

local function projects(opts)
  opts = opts or {}
  local entries, initial = finder()
  pickers
    .new(opts, {
      prompt_title = 'Projects',
      finder = entries,
      sorter = sorter(opts),
      sorting_strategy = 'ascending',
      layout_config = { prompt_position = 'top' },
      selection_strategy = 'closest',
      default_selection_index = initial,
      previewer = false,
      attach_mappings = function(buf, map)
        local function land(next_picker)
          return function()
            local entry = state.get_selected_entry()
            if not entry then return end
            actions.close(buf)
            if roots.switch(entry.value) and next_picker then next_picker({ cwd = entry.value, path = entry.value }) end
          end
        end
        local function bind(insert, normal, callback)
          map('i', insert, callback)
          map('n', normal, callback)
        end
        actions.select_default:replace(land())
        bind('<C-w>', 'w', land())
        bind('<C-f>', 'f', land(require('telescope.builtin').find_files))
        bind('<C-s>', 's', land(require('telescope.builtin').live_grep))
        bind('<C-r>', 'r', land(require('telescope.builtin').oldfiles))
        bind('<C-b>', 'b', land(function(o) telescope.extensions.file_browser.file_browser(o) end))

        local function refresh()
          if not vim.api.nvim_buf_is_valid(buf) then return end
          local picker = state.get_current_picker(buf)
          local updated, index = finder()
          picker.default_selection_index = index
          picker:refresh(updated)
        end
        local function selected_recent()
          local entry = state.get_selected_entry()
          if entry and entry.recent then return entry end
          if entry then vim.notify('Only recent projects have history to rename or forget') end
        end
        vim.api.nvim_create_autocmd('FocusGained', { buffer = buf, callback = refresh })
        bind('<C-d>', 'd', function()
          local entry = selected_recent()
          if entry and vim.fn.confirm('Forget ' .. entry.name .. ' in project history?', '&No\n&Yes', 1) == 2 then
            history.forget(entry.value)
            refresh()
          end
        end)
        bind('<C-n>', 'R', function()
          local entry = selected_recent()
          if not entry then return end
          vim.ui.input({ prompt = 'Project label: ', default = entry.name }, function(name)
            if not name or vim.trim(name) == '' then return end
            history.rename(entry.value, vim.trim(name))
            refresh()
          end)
        end)
        return true
      end,
    })
    :find()
end

return telescope.register_extension({ exports = { projects = projects } })
