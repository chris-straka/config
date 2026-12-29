-- Both Conform and the centered editor use this list. Reading a file
-- shouldn't load Conform (lazy until the first save) or run a formatter.
local M = {}

M.by_ft = {
  lua = { 'stylua' },
  python = { 'ruff_format' },
  go = { 'gofumpt', 'gofmt', stop_after_first = true },
  rust = { 'rustfmt' },
  -- Java: google-java-format to match the Ledger repo's Spotless pin
  -- (googleJavaFormat 1.28.0). Name uses hyphens: that is conform's
  -- canonical formatter name, and underscores do NOT resolve (conform
  -- then silently runs zero formatters and lsp_fallback hands Java to
  -- jdtls instead). With this set, conform handles Java and the
  -- lsp_fallback in the Shift+Alt+F map / format-on-save stays as
  -- backup only. jdtls formatting is NOT used when this resolves.
  java = { 'google-java-format' },
  csharp = { 'csharpier' }, -- replaces the csharpier VS Code extension
  sh = { 'shfmt' }, -- includes Bash scripts
  bash = { 'shfmt' },
  terraform = { 'terraform_fmt' }, -- ships with terraform itself
  javascript = { 'prettierd', 'prettier', stop_after_first = true },
  typescript = { 'prettierd', 'prettier', stop_after_first = true },
  javascriptreact = { 'prettierd', 'prettier', stop_after_first = true },
  typescriptreact = { 'prettierd', 'prettier', stop_after_first = true },
  svelte = { 'prettierd', 'prettier', stop_after_first = true },
  markdown = { 'prettierd', 'prettier', stop_after_first = true },
}

local prose = { markdown = true, mdx = true, text = true, rst = true, asciidoc = true, org = true }
local defaults = { ruff_format = 88, rustfmt = 100, stylua = 120, prettier = 80, csharpier = 100 }
local configs = {
  ruff_format = { '.ruff.toml', 'ruff.toml', 'pyproject.toml' },
  rustfmt = { '.rustfmt.toml', 'rustfmt.toml' },
  stylua = { '.stylua.toml', 'stylua.toml' },
  csharpier = { '.csharpierrc', '.csharpierrc.json', '.csharpierrc.yaml', '.csharpierrc.yml' },
  prettier = {
    'package.json',
    '.prettierrc',
    '.prettierrc.json',
    '.prettierrc.yml',
    '.prettierrc.yaml',
    '.prettierrc.json5',
    '.prettierrc.toml',
  },
}
for _, ext in ipairs({ 'js', 'cjs', 'mjs', 'ts', 'cts', 'mts' }) do
  table.insert(configs.prettier, '.prettierrc.' .. ext)
  table.insert(configs.prettier, 'prettier.config.' .. ext)
end

local function matches(patterns, file)
  for _, pattern in ipairs(type(patterns) == 'table' and patterns or { patterns }) do
    local target = pattern:find('/') and file or vim.fs.basename(file)
    if vim.glob.to_lpeg(pattern):match(target) then return true end
  end
  return false
end

-- Only read data. In particular, never run a project's JS or TS on open.
local function print_width(name, contents, file)
  local ok, opts = pcall(vim.json.decode, contents)
  if not ok then
    if name == 'package.json' then return nil end
    -- Literal top-level value in YAML, TOML, JSON5 or a JS object.
    for line in contents:gmatch('[^\r\n]+') do
      if not line:match('^%s*[#/*]') then
        local top = line:match('^(.-)%f[%w]overrides%f[%W]')
        local width = ((top or line) .. ','):match([=[%f[%w]printWidth["']?%s*[:=]%s*(%d+)%s*[,}#/]]=])
        if width or top then return width or false end
      end
    end
    return false
  end
  if name == 'package.json' then opts = opts.prettier end
  if not opts then return nil end
  if type(opts) ~= 'table' then return false end
  local width = opts.printWidth
  for _, override in ipairs(opts.overrides or {}) do
    if matches(override.files, file) and not matches(override.excludeFiles, file) then
      width = override.options.printWidth or width
    end
  end
  return width or false
end

local keys = { ruff_format = 'line-length', rustfmt = 'max_width', stylua = 'column_width' }
local function toml_width(name, contents, key)
  local section = name == 'pyproject.toml' and 'tool.ruff' or ''
  local current, found = '', section == ''
  for line in contents:gmatch('[^\r\n]+') do
    current = line:match('^%s*%[([^%]]+)%]') or current
    if current:match('^tool%.ruff%.') then found = true end
    if current == section then
      found = true
      local k, value = line:match('^%s*([%w_%-]+)%s*=%s*(%d+)')
      if k == key then return value end
    end
  end
  if found then return false end
end

-- Search up from the file, even when the terminal or tree is in another
-- project. nil skips unrelated manifests. false stops at a config that
-- leaves the formatter's width at its default.
local function project_width(formatter, file)
  for dir in vim.fs.parents(file) do
    for _, name in ipairs(configs[formatter]) do
      local path = vim.fs.joinpath(dir, name)
      local stat = vim.uv.fs_stat(path)
      if stat and stat.type == 'file' and stat.size < 1024 * 1024 then
        local contents = table.concat(vim.fn.readfile(path), '\n')
        local value
        if keys[formatter] then
          value = toml_width(name, contents, keys[formatter])
        else
          value = print_width(name, contents, vim.fs.relpath(dir, file))
        end
        if value ~= nil then return tonumber(value), true end
      end
    end
  end
end

function M.text_width(buf)
  local ft = vim.bo[buf].filetype
  if prose[ft] then return 90 end
  local formatter = (M.by_ft[ft] or {})[1]
  if formatter == 'prettierd' then formatter = 'prettier' end
  if not configs[formatter] then return 100 end
  local file = vim.api.nvim_buf_get_name(buf)
  if file ~= '' then
    local ok, width, configured = pcall(project_width, formatter, file)
    if ok and width and width > 0 and width % 1 == 0 then return width end
    if configured and formatter ~= 'prettier' then return defaults[formatter] end
  end
  if formatter == 'prettier' or formatter == 'stylua' or formatter == 'csharpier' then
    local width = tonumber((vim.b[buf].editorconfig or {}).max_line_length)
    if width and width > 0 then return width end
  end
  return defaults[formatter]
end

return M
