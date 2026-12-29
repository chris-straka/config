-- nvim --headless --noplugin -l ~/.config/nvim/tests/formatters.lua
vim.opt.rtp:prepend(vim.fn.stdpath('config'))
local formatters = require('config.formatters')
local base = vim.fn.tempname()
vim.fn.mkdir(base .. '/src', 'p')
local function write(file, lines) vim.fn.writefile(lines, base .. '/' .. file) end

local function check(ft, expected, editorconfig)
  local buf = vim.api.nvim_create_buf(false, false)
  local ext = ({ typescript = 'ts', typescriptreact = 'tsx' })[ft] or ft
  vim.api.nvim_buf_set_name(buf, base .. '/src/file.' .. ext)
  vim.bo[buf].filetype = ft
  vim.b[buf].editorconfig = { max_line_length = editorconfig }
  local width = formatters.text_width(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(width == expected, ('%s expected %d, got %s'):format(ft, expected, width))
end

check('python', 88)
check('rust', 100)
check('lua', 120)
check('go', 100)
for _, ft in ipairs({ 'javascript', 'typescript', 'javascriptreact', 'typescriptreact', 'svelte' }) do
  check(ft, 80)
end
check('typescript', 95, '95')
write('pyproject.toml', { '[tool.black]', 'line-length = 91', '[tool.ruff]', 'line-length = 104 # columns' })
write('src/pyproject.toml', { '[project]', 'name = "test"' })
check('python', 104)
write('src/pyproject.toml', { '[tool.ruff.lint]', 'select = ["E"]' })
check('python', 88)
write('src/.ruff.toml', { 'line-length = 96' })
check('python', 96)
write('.rustfmt.toml', { 'max_width = 160' })
check('rust', 160)
write('stylua.toml', { 'column_width = 110' })
check('lua', 110)
write('.csharpierrc.yaml', { 'printWidth: 115' })
check('csharp', 115)

write('package.json', { '{"prettier": {"printWidth": 105}}' })
write('src/package.json', { '{"name": "example"}' })
check('javascript', 105)
write('src/.prettierrc', {
  '{"printWidth": 92, "overrides": [',
  '  {"files": ["*.ts", "*.tsx"], "excludeFiles": "*.tsx", "options": {"printWidth": 98}}',
  ']}',
})
check('typescript', 98, '85')
check('typescriptreact', 92)
check('markdown', 90)
write('src/.prettierrc', { '{"useTabs": true}' })
check('javascript', 80)
vim.fn.delete(base .. '/src/.prettierrc')
write('src/prettier.config.mjs', { '// printWidth: 90', 'export default { printWidth: 108 };' })
check('svelte', 108)
write('src/prettier.config.mjs', { 'throw new Error("never run this");' })
check('svelte', 80)
vim.fn.delete(base, 'rf')
print('Formatter width checks passed')
