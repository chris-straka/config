-- Ported from lua/which/*.lua to which-key v3 (.add API).
-- Old .register() calls no longer work.
local ok, wk = pcall(require, 'which-key')
if not ok then return end

wk.add({
  { '<leader><Tab>', '<cmd>e#<cr>', desc = 'Prev buffer' },
  { '<leader>=', '<c-w>=', desc = 'Equal sizes' },
  -- Same peek as Shift+Cmd+E (open + reveal, cursor stays in code);
  -- Cmd+E focuses instead. See config/tree.lua.
  { '<leader>e', function() require('config.tree').peek(true) end, desc = 'Peek tree' },
  { '<leader>q', ':q<cr>', desc = 'Quit' },
  { '<leader>w', ':w!<cr>', desc = 'Write' },
  { '<leader>b', group = 'Buffers' },
  { '<leader>bb', "<cmd>lua require'telescope.builtin'.buffers({ sort_mru = true })<cr>", desc = 'Find buffer' },
  { '<leader>bd', '<cmd>lua MiniBufremove.delete(0)<CR>', desc = 'Close buffer' },
  { '<leader>bD', '<cmd>%bd<cr>', desc = 'Close all buffers' },
  { '<leader>L', '<cmd>Lazy<cr>', desc = 'Plugins (load state)' },
  { '<leader>x', group = 'Diagnostics and symbols' },
  { '<leader>xx', '<cmd>Telescope diagnostics<cr>', desc = 'Diagnostics' },
  { '<leader>xs', '<cmd>Telescope lsp_document_symbols<cr>', desc = 'Symbols' },
  { '<leader>t', desc = 'Terminal' },
  { '<leader>u', group = 'UI' },
  { '<leader>uh', desc = 'Inlay hints on/off' },
  { '<leader>cr', desc = 'Change tree root…' },
  { '<leader>cf', desc = 'Format code' },
  { '<leader>T', group = 'Test' },
  { '<leader>o', group = 'Tasks' },
  { '<leader>m', group = 'Markdown and multicursor' },
  { '<leader>d', group = 'Debug' },
  { '<leader>f', group = 'Find' },
  { '<leader>ff', '<cmd>Telescope find_files<cr>', desc = 'Files' },
  { '<leader>fc', '<cmd>Telescope git_status<cr>', desc = 'Changed files' },
  { '<leader>fg', '<cmd>Telescope live_grep<cr>', desc = 'Grep' },
  { '<leader>fp', '<cmd>Telescope projects<cr>', desc = 'Projects' },
  { '<leader>fr', '<cmd>Telescope oldfiles<cr>', desc = 'Recent files' },
  { '<leader>rn', desc = 'Rename symbol' },
  { '<leader>ra', desc = 'Change all occurrences in file' },
  { '<leader>h', desc = 'Window left / file tree' },
  { '<leader>l', desc = 'Window right' },
  { '<leader>a', desc = 'Pin file (harpoon)' },
  { '<leader>S', group = 'Session' },
  { '<leader>g', group = 'Git' },
  { '<leader>gg', desc = 'Neogit' },
  { '<leader>gd', desc = 'Diff (toggle)' },
  { '<leader>gp', desc = 'Preview hunk' },
  { '<leader>gr', desc = 'Reset hunk' },
  { '<leader>gs', desc = 'Stage hunk' },
  { '<leader>gy', desc = 'Copy GitHub link' },
  { '<leader>gb', desc = 'Blame' },
  -- LSP lives on gd/gr/gi/K/<leader>rn/<leader>ca (see lsp.lua) — the old
  -- 'm'-prefix duplicates were removed; one family only.
})
