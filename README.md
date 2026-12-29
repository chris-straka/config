# config

Personal machine config, one Ghostty tab per project. New machine:
`git clone https://github.com/chris-straka/config.git ~/config &&
~/config/install.sh`, then restart Ghostty. On macOS it also builds
`/Applications/nvim.app`, so typing "nvim" in Spotlight opens a Ghostty
window on `ghostty/nvim-launcher` (icon in `macos/`).

| dir | what | live path |
| --- | ---- | --------- |
| `nvim/` | Neovim (lazy.nvim) — simple terminal toggles, project lualine, VSCode folds, tree on startup | `~/.config/nvim` |
| `ghostty/` | Ghostty — hidden tab bar, Shift+Cmd+H/L tab nav, Cmd+digits/letters to nvim | `~/.config/ghostty` |
| `muse/` | Muse Code `settings.json` (MCP server list, no secrets) | `~/.config/muse/settings.json` |
| `zsh/` | `.zshrc`, `.zprofile` | `~` |
| `git/` | `.gitconfig` | `~` |

Everything is symlinked into place, so the live paths are the source of
truth — edit in place, commit here. `nvim/tests/smoke.lua` is the headless
check (`nvim --headless --noplugin -l ~/config/nvim/tests/smoke.lua`).

Never versioned: `muse/auth.json` (live OAuth tokens), `*.lock`,
`*.bak-*`, `.DS_Store` — see the `.gitignore` files.

## Working in one pane

Open a Ghostty tab per project with Shift+Cmd+T. Cmd+T inside Neovim
opens a floating terminal for that project. Cmd+1 through Cmd+0 switch
between jobs. `Ctrl+\` toggles the float. In a terminal, left Option+N
enters scrollback, and `i` resumes typing. Pipes and backslashes go to the shell.

| In Normal mode | Action |
| --- | --- |
| `Space fc` | Review changed files with a diff preview |
| `Space gp` / `Space gb` | Preview the current hunk / toggle line blame |
| `Space gd` | Toggle a side-by-side diff |
| `gr` / `gi` | Find references / implementations with the language server |
| `Space xx` / `Space xs` | Browse diagnostics / symbols in Telescope |
| `Space mc` | Change whole-word matches in this buffer (Neovim 0.13+) |
| `Space de` | Inspect a variable or selection in a float while paused in the debugger |
| `Space rn` | Rename a symbol across files with the language server |

For multiple cursors put the cursor on a word, press `Space mc` (built-in
`zq*gvc`), type the replacement, then press Esc and Ctrl+L. One `u` undoes
the change. This also edits matches inside comments and strings.

With `jupytext` on PATH, notebooks open as Markdown. Use `:w` to save
the notebook explicitly. Conversion runs against a temporary copy and
leaves adjacent Markdown files alone. Without Jupytext, Neovim opens the
notebook as JSON.

Use `:Lazy check` for plugin updates and `:Mason` for editor tools.
Keep google-java-format aligned with Ledger's Spotless version. Xcode
provides SourceKit for Swift, and Kotlin starts in a project with a build file.
