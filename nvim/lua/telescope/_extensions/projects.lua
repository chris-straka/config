-- Preserve :Telescope projects, Ctrl+R and Space fp with mini.visits.
local telescope = require('telescope')
local actions = require('telescope.actions')
local pickers = require('telescope.pickers')
local state = require('telescope.actions.state')
local history = require('config.project_history')

local function finder()
  return require('telescope.finders').new_table({
    results = history.list(),
    entry_maker = function(row)
      local path = vim.fn.fnamemodify(row.path, ':~')
      return { value = row.path, name = row.name, ordinal = row.name .. ' ' .. path, display = row.name .. '  ' .. path }
    end,
  })
end

local function projects(opts)
  opts = opts or {}
  pickers
    .new(opts, {
      prompt_title = 'Recent projects',
      finder = finder(),
      sorter = require('telescope.config').values.generic_sorter(opts),
      previewer = false,
      attach_mappings = function(buf, map)
        local function land(next_picker)
          return function()
            local entry = state.get_selected_entry()
            if not entry then return end
            actions.close(buf)
            if require('config.projects').switch(entry.value) and next_picker then
              next_picker({ cwd = entry.value, path = entry.value })
            end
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
          if vim.api.nvim_buf_is_valid(buf) then state.get_current_picker(buf):refresh(finder()) end
        end
        vim.api.nvim_create_autocmd('FocusGained', { buffer = buf, callback = refresh })
        bind('<C-d>', 'd', function()
          local entry = state.get_selected_entry()
          if entry and vim.fn.confirm('Forget ' .. entry.name .. ' in project history?', '&No\n&Yes', 1) == 2 then
            history.forget(entry.value)
            refresh()
          end
        end)
        bind('<C-n>', 'R', function()
          local entry = state.get_selected_entry()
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
