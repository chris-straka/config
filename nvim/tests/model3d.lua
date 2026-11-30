-- 3D models render as a picture in their buffer: f3d offscreen for
-- meshes, the saved thumbnail for .blend. Needs the real plugins and
-- f3d/zstd/magick, so NOT --noplugin. Run:
--   nvim --headless --cmd "set columns=200" --cmd "set lines=50" -c "luafile ~/.config/nvim/tests/model3d.lua"
local failures = 0
local function check(name, ok)
  if ok then
    print('PASS: ' .. name)
  else
    failures = failures + 1
    print('FAIL: ' .. name)
  end
end

local model = require('config.model3d')
check('glb handled', model.handles('/x/Fox.GLB'))
check('blend handled', model.handles('/x/a.blend'))
check('lua not handled', not model.handles('/x/a.lua'))

-- .blend thumbnail parsing, both header formats, from synthetic files.
local function le32(n)
  return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end
local px = string.rep('\255\0\0\255', 4) -- 2x2 red
local test_body = le32(2) .. le32(2) .. px
local rend = string.rep('\0', 16)
local function small(code, body) return code .. le32(#body) .. string.rep('\0', 8) .. le32(0) .. le32(1) .. body end
local legacy = 'BLENDER-v301' .. small('REND', rend) .. small('TEST', test_body)
local w, h, rgba = model.blend_thumbnail(legacy)
check('legacy .blend thumbnail found', w == 2 and h == 2 and rgba == px)
local function large(code, body)
  return code .. le32(0) .. string.rep('\0', 8) .. le32(#body) .. le32(0) .. le32(1) .. le32(0) .. body
end
local b5 = 'BLENDER17-01v0502' .. large('REND', rend) .. large('TEST', test_body)
w, h, rgba = model.blend_thumbnail(b5)
check('Blender 5 .blend thumbnail found', w == 2 and h == 2 and rgba == px)
check('no thumbnail -> nil', model.blend_thumbnail('BLENDER17-01v0502' .. large('REND', rend) .. large('ENDB', '')) == nil)
check('not a blend -> nil', model.blend_thumbnail('glTF') == nil)

local function wait_render(path)
  local out, done = nil, false
  model.render(path, function(p) out, done = p, true end)
  vim.wait(30000, function() return done end, 50)
  return out
end
local function png_size(p) return vim.system({ 'magick', 'identify', '-format', '%w %h', p }):wait().stdout end

local fox = vim.env.HOME .. '/Games/_refs/khronos-gltf-samples/Fox.glb'
if vim.uv.fs_stat(fox) and vim.fn.executable('f3d') == 1 then
  local png = wait_render(fox)
  check('f3d renders a glb to a PNG', png ~= nil and png_size(png) == '1200 900')
  check('second render is the cached PNG', wait_render(fox) == png)
end
local victoria = vim.env.HOME .. '/Games/_refs/blender-studio-spritefright-victoria/victoria.blend'
if vim.uv.fs_stat(victoria) then
  local png = wait_render(victoria)
  check('compressed .blend thumbnail becomes a PNG', png ~= nil and png_size(png):match('^512 ') ~= nil)
end

-- :edit of a model: picture buffer, not mesh bytes, no viewer launched.
local jobs = 0
local jobstart = vim.fn.jobstart
vim.fn.jobstart = function()
  jobs = jobs + 1
  return 0
end
if vim.uv.fs_stat(fox) then
  vim.cmd('edit ' .. vim.fn.fnameescape(fox))
  local buf = vim.api.nvim_get_current_buf()
  vim.wait(30000, function() return vim.b[buf].model3d_png ~= nil end, 50)
  check(':edit keeps the model path as the buffer name', vim.api.nvim_buf_get_name(buf) == fox)
  check(':edit shows no mesh bytes', table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) == '')
  check(':edit buffer is not writable', vim.bo[buf].buftype == 'nowrite' and not vim.bo[buf].modifiable)
  check(':edit gets the render', vim.b[buf].model3d_png ~= nil)
  check('image.nvim takes the buffer', vim.bo[buf].filetype == 'image_nvim')
  check(':edit launches no viewer window', jobs == 0)
  vim.api.nvim_feedkeys('gx', 'x', false)
  check('gx opens the interactive viewer', jobs == 1)
end
vim.fn.jobstart = jobstart

if failures > 0 then
  print(failures .. ' check(s) failed')
  os.exit(1)
end
print('model3d checks passed')
vim.cmd('qa!')
