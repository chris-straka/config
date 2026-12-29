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

-- The plugin sizes whole windows. For a single file, measure the actual
-- text area, leaving the machine override as a cap on the total width.
M.center_width = vim.g.center_width or 120

local BASE = 40
-- Keep the plugin's usual minimum for other layouts. A single file may
-- need a thinner pad, especially beside the tree.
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

-- Adjust a single editor column for the file type and any open tree.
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
  local buf = vim.api.nvim_win_get_buf(win)
  local bo = vim.bo[buf]
  if bo.buftype ~= '' or bo.filetype == 'no-neck-pain' then return nil end
  if not tree and _G.NoNeckPain.config.width ~= M.center_width then return nil end
  -- Read the project's settings once for both pads and subsequent resizes.
  local text = vim.b[buf].center_text_width
  if not text then
    text = require('config.formatters').text_width(buf)
    vim.b[buf].center_text_width = text
  end
  -- Account for line numbers, signs and both window separators. Put
  -- any odd column on the right so the text width stays exact.
  local width = text + vim.fn.getwininfo(win)[1].textoff + 2
  if vim.g.center_width then width = math.min(width, vim.g.center_width) end
  local left = gutter(width)
  local right = vim.o.columns - width - left
  if left <= 0 then return 0 end
  if not tree then return side == 'left' and left or right end
  -- Left to right: pad | tree | code | pad, one separator each.
  left = left - vim.api.nvim_win_get_width(tree) - 1
  if side == 'left' then return math.max(left, 0) end
  if left < 0 then right = right + left + 1 end
  return math.max(right, 0)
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
  -- Wait for filetype detection, and ignore floats, sidebars and stale events.
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'FileType', 'BufFilePost' }, {
    group = vim.api.nvim_create_augroup('CenteredFileWidth', { clear = true }),
    callback = function(event)
      if vim.bo[event.buf].buftype ~= '' then return end
      vim.b[event.buf].center_text_width = nil
      if not state.enabled then return end
      vim.schedule(function()
        if not state.enabled or not state:is_active_tab_registered() then return end
        local win = state:get_side_id('curr')
        if not win or not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= event.buf then return end
        require('no-neck-pain.main').init('file-width')
      end)
    end,
  })
end

return M
