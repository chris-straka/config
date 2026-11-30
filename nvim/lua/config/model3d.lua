-- 3D models render as a picture in the code window instead of opening a
-- viewer app: f3d draws GLB/FBX/OBJ/... offscreen to a PNG, and a .blend
-- shows the thumbnail Blender saved inside it. image.nvim puts the PNG
-- in the buffer (`:edit`, the tree's l/Enter) and in the tree's hover
-- preview. Renders are cached by path, size and mtime. In a model buffer
-- gx still opens the interactive viewer (f3d, or Blender for .blend).
local M = {}

local VIEWER_EXTS = {
  glb = true,
  gltf = true,
  fbx = true,
  obj = true,
  stl = true,
  ply = true,
  dae = true,
  ['3ds'] = true,
  usd = true,
  usdz = true,
}

-- Render size for f3d; image.nvim scales it to the window.
M.resolution = '1200,900'
-- Blender thumbnails are 128px: blow them up so they read in a window.
M.blend_size = 512
-- Bytes of a (decompressed) .blend read to find the thumbnail, which
-- Blender writes as the second block, right after REND.
M.blend_read = 8 * 1024 * 1024

local function ext_of(path) return path:lower():match('%.([%w%d]+)$') end

---@param path string absolute file path
---@return boolean true when the path is a 3D model this module handles
function M.handles(path)
  local ext = ext_of(path)
  if ext == 'blend' then return true end
  return ext ~= nil and VIEWER_EXTS[ext] or false
end

-- Interactive viewer, detached: quitting nvim leaves it open.
---@param path string absolute file path
function M.open(path)
  if ext_of(path) == 'blend' then
    vim.fn.jobstart({ 'open', '-a', 'Blender', path }, { detach = true })
    return
  end
  if vim.fn.executable('f3d') == 1 then
    vim.fn.jobstart({ 'f3d', path }, { detach = true })
    return
  end
  vim.notify('f3d not installed (brew install f3d): using the OS viewer', vim.log.levels.WARN)
  vim.ui.open(path)
end

local function u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end

-- The thumbnail block (TEST: width, height, RGBA rows bottom-up) of a
-- decompressed .blend prefix. Both headers: the legacy 12-byte one
-- ("BLENDER-v301", 24-byte blocks) and Blender 5's ("BLENDER17-01v0502",
-- 32-byte blocks: code, sdna, old, len, nr).
---@param data string
---@return integer? width, integer? height, string? rgba
function M.blend_thumbnail(data)
  if data:sub(1, 7) ~= 'BLENDER' then return nil end
  local pos, hsize, large
  if data:sub(8, 9) == '17' then
    if data:sub(13, 13) ~= 'v' then return nil end
    pos, hsize, large = 18, 32, true
  else
    if data:sub(9, 9) ~= 'v' then return nil end
    pos, hsize = 13, data:sub(8, 8) == '-' and 24 or 20
  end
  while pos + hsize - 1 <= #data do
    local code = data:sub(pos, pos + 3)
    local len = large and (u32(data, pos + 16) + u32(data, pos + 20) * 4294967296) or u32(data, pos + 4)
    if code == 'TEST' then
      local w, h = u32(data, pos + hsize), u32(data, pos + hsize + 4)
      local start = pos + hsize + 8
      local rgba = data:sub(start, start + w * h * 4 - 1)
      if w > 0 and h > 0 and #rgba == w * h * 4 then return w, h, rgba end
      return nil
    end
    if code == 'ENDB' then return nil end
    pos = pos + hsize + len
  end
  return nil
end

local function cache_png(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end
  local dir = vim.fn.stdpath('cache') .. '/model3d'
  vim.fn.mkdir(dir, 'p')
  local key = vim.fn.sha256(path .. ':' .. stat.size .. ':' .. stat.mtime.sec .. '.' .. stat.mtime.nsec)
  return dir .. '/' .. key .. '.png'
end

local function render_blend(path, png, done)
  local read = 'if [ "$(head -c4 "$1" | xxd -p)" = 28b52ffd ]; then zstd -dcq -- "$1"; else cat -- "$1"; fi 2>/dev/null | head -c '
    .. M.blend_read
  vim.system({ 'sh', '-c', read, '_', path }, {}, function(res)
    local w, h, rgba = M.blend_thumbnail(res.stdout or '')
    if not w then return done(nil, 'no thumbnail saved in this .blend') end
    local size = M.blend_size .. 'x' .. M.blend_size
    vim.system(
      { 'magick', '-size', w .. 'x' .. h, '-depth', '8', 'rgba:-', '-flip', '-resize', size, png },
      { stdin = rgba },
      function(conv) done(conv.code == 0 and png or nil, 'magick failed') end
    )
  end)
end

local function render_f3d(path, png, done)
  if vim.fn.executable('f3d') == 0 then return done(nil, 'f3d not installed') end
  local tmp = png .. '.tmp.png'
  vim.system({
    'f3d',
    '--output=' .. tmp,
    '--resolution=' .. M.resolution,
    '--filename=false',
    '--axis=false',
    '--animation-progress=none',
    path,
  }, {}, function(res)
    if res.code ~= 0 or not vim.uv.fs_stat(tmp) then return done(nil, 'f3d could not render it') end
    vim.uv.fs_rename(tmp, png)
    done(png)
  end)
end

-- Callbacks waiting on a render, by PNG path (holding j over a folder
-- of models starts each render once).
local pending = {}

-- Render `path` to a cached PNG; `cb(png)` runs on the main loop, with
-- nil and a reason when it cannot be drawn.
---@param path string absolute model path
---@param cb fun(png: string?, err: string?)
function M.render(path, cb)
  local png = cache_png(path)
  if not png then return cb(nil, 'missing') end
  if vim.uv.fs_stat(png) then return cb(png) end
  if pending[png] then
    table.insert(pending[png], cb)
    return
  end
  pending[png] = { cb }
  local function done(out, err)
    vim.schedule(function()
      local waiting = pending[png] or {}
      pending[png] = nil
      for _, fn in ipairs(waiting) do
        fn(out, out == nil and err or nil)
      end
    end)
  end
  if ext_of(path) == 'blend' then
    render_blend(path, png, done)
  else
    render_f3d(path, png, done)
  end
end

local function image_api()
  local ok, image = pcall(require, 'image')
  if ok and image.is_enabled() then return image end
  return nil
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

-- Draw the buffer's render in a window showing it. image.nvim's
-- hijack_buffer keeps one image per window+buffer and re-renders it on
-- later calls, so this runs on every BufWinEnter.
local function draw(buf, win)
  local png = vim.b[buf].model3d_png
  local image = png and image_api()
  if not image or not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then return end
  pcall(image.hijack_buffer, png, win, buf)
end

-- BufReadCmd: the buffer holds the picture, never the mesh bytes.
local function read(ev)
  local buf, path = ev.buf, vim.fn.fnamemodify(ev.file, ':p')
  vim.bo[buf].buftype = 'nowrite'
  vim.bo[buf].swapfile = false
  set_lines(buf, { '' })
  vim.keymap.set('n', 'gx', function() M.open(path) end, { buffer = buf, desc = 'Open in the 3D viewer' })
  if not image_api() then
    set_lines(buf, { '', '  ' .. vim.fn.fnamemodify(path, ':t') .. ': gx opens the viewer' })
    return
  end
  M.render(path, function(png, err)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    if not png then
      set_lines(buf, { '', '  ' .. vim.fn.fnamemodify(path, ':t') .. ': ' .. err })
      return
    end
    vim.b[buf].model3d_png = png
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      draw(buf, win)
    end
  end)
end

function M.patterns()
  local pats = { '*.blend' }
  for ext in pairs(VIEWER_EXTS) do
    table.insert(pats, '*.' .. ext)
  end
  table.sort(pats)
  return pats
end

function M.setup()
  local group = vim.api.nvim_create_augroup('Model3D', { clear = true })
  local pats = M.patterns()
  vim.api.nvim_create_autocmd('BufReadCmd', { group = group, pattern = pats, callback = read })
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'WinNew', 'TabEnter' }, {
    group = group,
    pattern = pats,
    callback = function(ev) draw(ev.buf, vim.api.nvim_get_current_win()) end,
  })
end

return M
