-- File tree width: one fixed width per project that only ever grows.
-- Starts at 40; when a visible row does not fit, the tree widens to fit
-- it and that project keeps the new width (saved in the state dir, so
-- the next nvim opens there straight away). Collapsing never shrinks it.
--
-- The tree also sits inside the left gutter: the pad beside it gives up
-- exactly the columns the tree takes, so opening, closing or growing the
-- tree never moves the code. When the gutter is too narrow for the tree
-- the code shifts by the difference only.
local M = {}

-- Keep code at its usual width. Measure problem statements in text columns.
M.center_width = vim.g.center_width or 120
local STATEMENT_TEXT = 90
local STATEMENT = '*/Algs/leetcode/*/README.md'
local statement_path = vim.regex(vim.fn.glob2regpat(STATEMENT))

local BASE = 40
-- Drop code pads of ten columns or less on narrower screens. Enforced
-- here instead of in its config, because the sliver of gutter left
-- beside the tree must stay, however thin, for the code to stay put.
local MIN_PAD = 10

local widths = {} ---@type table<string, integer>

-- Headless runs (the tests) never write to the real file.
local function store_path()
  if vim.g.tree_width_file then return vim.g.tree_width_file end
  if #vim.api.nvim_list_uis() == 0 then return nil end
  return vim.fn.stdpath('state') .. '/tree_width.json'
end

-- Merge in what is on disk (another nvim may have grown a project).
local function load()
  local path = store_path()
  if not path or vim.fn.filereadable(path) ~= 1 then return end
  local ok, saved = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), '\n')) end)
  if not ok or type(saved) ~= 'table' then return end
  for root, w in pairs(saved) do
    if type(w) == 'number' then widths[root] = math.max(w, widths[root] or 0) end
  end
end

local function save()
  local path = store_path()
  if not path then return end
  load()
  pcall(function()
    vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    vim.fn.writefile({ vim.json.encode(widths) }, path)
  end)
end

-- The git root when there is one, so re-rooting the tree into a
-- subfolder keeps the project's width.
local function project()
  local ok, core = pcall(require, 'nvim-tree.core')
  local dir = ok and core.get_cwd() or nil
  dir = dir or vim.fn.getcwd()
  return vim.fs.root(dir, '.git') or dir
end

-- Width of one gutter with the tree closed.
local function gutter(width) return math.floor((vim.o.columns - (width or M.center_width)) / 2) end

-- Growth stops where the gutter ends, or at 60 on smaller screens, so
-- one very long generated name cannot push the code around.
local function cap()
  local small = math.min(60, math.max(BASE, math.floor(vim.o.columns / 2)))
  return math.max(gutter() - 2, small)
end

local function current() return math.min(widths[project()] or BASE, cap()) end

-- nvim-tree's view.width: asked on every open.
function M.width()
  load()
  return current()
end

-- Columns the widest visible row needs (the root label does not count).
local function needed(buf, win)
  local widest = 0
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 1, -1, false)) do
    if #line > widest then widest = math.max(widest, vim.fn.strdisplaywidth(line)) end
  end
  return widest + vim.fn.getwininfo(win)[1].textoff + 1
end

local function on_rendered(data)
  local win = data.winnr
  if not win or not vim.api.nvim_win_is_valid(win) then return end
  local want = math.min(needed(data.bufnr, win), cap())
  if want > current() then
    widths[project()] = want
    save()
  end
  if vim.api.nvim_win_get_width(win) == current() then return end
  vim.api.nvim_win_set_width(win, current())
  -- Past the render: the pads take up the change once the tree stands.
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) then require('config.tree').tree_opened() end
  end)
end

-- Adjust a single editor column for a problem statement or an open tree.
-- Leave other layouts and manual width changes to the plugin.
local function single_pad(side, state)
  local tree
  for name, int in pairs(state:get_integrations()) do
    if int.id ~= nil then
      if name ~= 'NvimTree' or not vim.api.nvim_win_is_valid(int.id) then return nil end
      tree = int.id
    end
  end
  local columns = state:get_columns() - (tree and 1 or 0)
  for _, s in ipairs({ 'left', 'right' }) do
    if state:is_side_enabled_and_valid(s) then columns = columns - 1 end
  end
  if columns ~= 1 then return nil end
  local win = state:get_side_id('curr')
  local file = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
  local reading = statement_path:match_str(file) ~= nil
  if not tree and not reading then return nil end
  local width = M.center_width
  if reading then
    -- Account for the number/sign columns and both window separators.
    width = math.min(width, STATEMENT_TEXT + vim.fn.getwininfo(win)[1].textoff + 2)
  end
  local left = gutter(width)
  -- Put any odd column on the right so the statement stays at 90.
  local right = reading and vim.o.columns - width - left or left
  local minimum = reading and 0 or MIN_PAD
  if left <= minimum then return 0 end
  if not tree then return side == 'left' and left or right end
  -- Left to right: pad | tree | code | pad, one separator each.
  left = left - vim.api.nvim_win_get_width(tree) - 1
  if side == 'left' then return math.max(left, 0) end
  if left < 0 then right = right + left + 1 end
  return right > minimum and right or 0
end

-- Wire both halves up. Pokes no-neck-pain internals like nnp_guard does:
-- revisit on plugin updates past 0df6659.
function M.setup_tree()
  local api = require('nvim-tree.api')
  api.events.subscribe(api.events.Event.TreeRendered, function(data) pcall(on_rendered, data) end)
end

function M.setup_pads()
  local ui = require('no-neck-pain.ui')
  local state = require('no-neck-pain.state')
  local orig = ui.get_side_width
  ui.get_side_width = function(side)
    if state:is_side_enabled(side) then
      local ok, pad = pcall(single_pad, side, state)
      if ok and pad then return pad end
    end
    local width = orig(side)
    return width > MIN_PAD and width or 0
  end

  -- Switching files in the same window doesn't fire the plugin's WinEnter.
  -- Recompute after the new buffer has replaced the old one.
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'BufWinLeave' }, {
    group = vim.api.nvim_create_augroup('AlgsStatementWidth', { clear = true }),
    pattern = STATEMENT,
    callback = function()
      vim.schedule(function()
        if state.enabled and state:is_active_tab_registered() then
          require('no-neck-pain.main').init('algs:statement')
        end
      end)
    end,
  })
end

return M
