# mise is on the main Mac only; other fleet Macs get Node etc. from Homebrew.
[ -x "$HOME/.local/bin/mise" ] && eval "$("$HOME/.local/bin/mise" activate zsh)"
# NOTE: no shims dir on PATH -- `mise activate` already handles shims.
# (Old line kept in ~/.zshrc.bak.20260912 if anything non-interactive misses it.)

# Go tools (gopls, gofumpt, dlv) are `go install`ed here, not via Mason:
# Mason runs `go` through mise's shim, which drops GOBIN, so its Go installs
# always misfire. Plain `go install <pkg>` in any shell lands here too.
export PATH="$HOME/go/bin:$PATH"

# Algs practice commands in Ghostty and Neovim terminals.
if [[ -d "$HOME/Algs/bin" && ":$PATH:" != *":$HOME/Algs/bin:"* ]]; then
  export PATH="$PATH:$HOME/Algs/bin"
fi

# Only the calling shell can change its own directory. Run first so a
# relative retry path (or a bare retry) resolves from the original cwd.
if [[ -n $NVIM && -d "$HOME/Algs/bin" ]]; then
  _algs_practice() {
    local tool=$1
    shift
    "$HOME/Algs/bin/$tool" "$@" || return $?
    # Like the commands, honor the last --open or --no-open flag.
    if (( ${argv[(I)--no-open]} > ${argv[(I)--open]} )); then return 0; fi
    if [[ $PWD != "$HOME/Algs" ]]; then builtin cd -- "$HOME/Algs"; fi
  }
  random() { _algs_practice random "$@"; }
  retry()  { _algs_practice retry "$@"; }
  fetch()  { _algs_practice fetch "$@"; }
fi

# history: large, shared across sessions, no dupes
HISTFILE="$HOME/.zsh_history"
HISTSIZE=50000
SAVEHIST=50000
setopt append_history share_history hist_ignore_all_dups hist_reduce_blanks

# Keep emacs-style keys (Ctrl+A/E): zsh picks vi mode when EDITOR contains "vi".
bindkey -e

# completion: cache + case-insensitive matching (built-in, no plugins needed)
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "$HOME/.zsh_cache"
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'

# Added by LM Studio CLI (lms)
export PATH="$PATH:$HOME/.lmstudio/bin"
# End of LM Studio CLI section

# bun completions
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"
# The following lines have been added by Docker Desktop to enable Docker CLI completions.
fpath=($HOME/.docker/completions $fpath)
autoload -Uz compinit
compinit
# End of Docker CLI completions

export ANDROID_HOME=$HOME/Library/Android/sdk
export PATH=$PATH:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator
export ANDROID_NDK_HOME=$HOME/Library/Android/sdk/ndk/30.0.16138531

# pnpm
export PNPM_HOME="$HOME/Library/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac
# pnpm end

# mr: resume a Muse Code session without retyping flags.
# Usage: mr <session-id>  (bare mr resumes the last session)
mr() {
  if [ -n "$1" ]; then muse resume "$1" --yolo; else muse resume --last --yolo; fi
}

# mc: start a Muse Code session with --yolo (approval + sandbox bypassed).
# Usage: mc [muse args...]  (args pass through, e.g. mc "fix the build")
mc() {
  muse --yolo "$@"
}

# prompt: `c@z ~ %` shape — user@host white, directory mauve, dimmed %
# (mauve moved from the username to the path on request)
PROMPT='%F{#FFFFFF}%n@%m%f %F{#CBA6F7}%1~%f %F{#6C7086}%#%f '

export NARGO_HOME="$HOME/.nargo"

export PATH="$PATH:$NARGO_HOME/bin"
export PATH="$HOME/.bb:$PATH"

# Vite+ bin (https://viteplus.dev)
[ -s "$HOME/.config/vite-plus/env" ] && . "$HOME/.config/vite-plus/env"

# Claude Code with permission prompts skipped (interactive shells only; build tools still find /usr/bin/cc)
alias cc="claude --dangerously-skip-permissions"
# Resume a Claude Code session, picker when bare (cr <id> resumes that session)
alias cr="claude --dangerously-skip-permissions --resume"
# czcode's terminal app, scoped to this folder's project (a all; see czcode/ccez/docs/phase-7.md)
alias ct="cz tui"

# MEGAcmd CLI (mega-put, mega-get, ...); replaces the old mega MCP.
export PATH="$PATH:/Applications/MEGAcmd.app/Contents/MacOS"
