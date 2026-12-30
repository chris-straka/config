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
between jobs. `Ctrl+\` always shows or hides the same shell.

In Normal mode, `\` opens the terminal. Inside the terminal, `\` hides it
if you haven't typed yet or have paused for two seconds. While typing,
it inserts a backslash immediately. In zsh, press Ctrl+V then `\` to
insert a literal backslash after a pause. Pasted text goes through unchanged.

Scroll to read output or drag and press Cmd+C to copy. In Ghostty,
hold Command over a web link to underline it and click to open it in
your browser. Typing or reopening the terminal returns to the prompt
with any unfinished command intact.

In Neovim's zsh terminals, `random`, `retry` and `fetch` switch the calling
shell to `~/Algs` after success. Use `--no-open` to stay where you are.

With one editor pane, Neovim centers code at the formatter's target width.
Python defaults to 88 columns, JS/TS and Svelte to 80, Rust to 100 and
Lua to 120. Other code gets 100. Markdown, plain text, MDX, reStructuredText,
AsciiDoc and Org keep a 90-column reading width.

The gutters follow explicit widths in nearby Ruff, Prettier, rustfmt,
StyLua and CSharpier configs. Neovim reads literal settings without running
project code, so computed widths can fall back to the default. Line numbers
and signs get their own space. Narrow windows use the available width.
`Space z` toggles centering. This only changes the view.

| In Normal mode | Action |
| --- | --- |
| `gx` / ⌘-click | Open a web link in the default browser. `gx` also opens local files. |
| `gd` / ⌘-click | Jump to a code symbol’s definition with the language server. |
| `Ctrl+R` / `Space fp` | Switch projects, recent first |
| `Space fc` | Review changed files with a diff preview |
| `Space gp` / `Space gb` | Preview the current hunk / toggle line blame |
| `Space gd` | Toggle a side-by-side diff |
| `gr` / `gi` | Find references / implementations with the language server |
| `Space xx` / `Space xs` | Browse diagnostics / symbols in Telescope |
| `Space mc` | Change whole-word matches in this buffer (Neovim 0.13+) |
| `Space de` | Inspect a variable or selection in a float while paused in the debugger |
| `Space rn` | Rename a symbol across files with the language server |

In Ghostty on the Mac, hold ⌘ to underline links and code symbols in blue.
Hover over a Markdown link label to see its URL in place of the filename
in the status bar. Moving away restores the filename.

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

## Shared project history

Press `Ctrl+R` in Normal mode, type part of a project name or path, then
press Enter. The tree, tab directory and new terminals follow your choice.
Other Ghostty tabs keep their own directories and share the recent list.
If the current project is first, the previous recent project is highlighted
so `Ctrl+R` then Enter switches back.

Below recents, `[on disk]` marks other projects in `~/SWE` and `~/Games`.
Typing searches both groups, with recent matches first. Opening or refreshing
the picker checks for project markers such as `.git` and `Cargo.toml` in
direct children and one level inside collections such as `Games/_blender`
and `Games/_tools`. It skips hidden folders and stops at ordinary project
roots. Only opening a project adds it to history.

Inside the picker, `Ctrl+F` finds files, `Ctrl+B` browses, `Ctrl+S` searches
text and `Ctrl+R` lists recent files in the selected project. `Ctrl+N`
renames a recent project. `Ctrl+D` asks before forgetting a recent project.
If the folder is still discoverable, it returns to the `[on disk]` group.
Both actions leave the directory on disk alone.

The local `:Telescope projects` extension uses mini.visits, sorted newest
first. The first launch imports project.nvim's JSON and text histories
without changing them. Each Neovim process appends its visits to
`stdpath('state')/projects/visits.jsonl` on this Mac and reads new entries
on focus and when opening the picker. There is no exit-time overwrite.

Run `nvim --headless --noplugin -l ~/.config/nvim/tests/projects.lua`
to test migration, discovery, concurrent updates and restart in isolated editors.
