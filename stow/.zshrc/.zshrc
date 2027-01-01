# Prompt: show current directory in bold blue with a pink arrow
PS1='%F{blue}%B%~%b%f %F{green}❯%f '

# History configuration
HISTFILE=~/.zsh_history       # File to save command history
HISTSIZE=100000           # Max commands in memory
SAVEHIST=100000           # Max commands saved to file
setopt inc_append_history # Append commands to history immediately

# Enable completion system
autoload -U compinit && compinit

# Key bindings
bindkey -e                                   # Use Emacs-style bindings
bindkey "^[[A" history-search-backward
bindkey "^[[B" history-search-forward
bindkey '^[[1;5D' backward-word # Bind Ctrl+Left to backward-word
bindkey '^[[1;5C' forward-word # Bind Ctrl+Right to forward-word

# Aliases
alias grep='grep --color=auto'
alias diff='diff --color=auto'
alias ip='ip -c=auto'
alias mv='mv -i'
alias ls='eza -lh --group-directories-first --icons=auto'
alias lsa='ls -a'
alias lt='eza --tree --level=2 --long --icons --git'
alias lta='lt -a'
alias ff="fzf --preview 'bat --style=numbers --color=always {}'"
alias ssh='TERM=xterm-256color ssh'
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'

# Plugins
source ~/.zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
source ~/.zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh  # Must be last

# Exports
typeset -U path PATH
path=("$HOME/.local/bin" "${path[@]}")

# The two profiles share CODEX_HOME, including login and history.
codex-work() { _dotfiles_codex work "$@" }
codex-personal() { _dotfiles_codex personal "$@" }

codex() {
    local mode=personal file="$HOME/.config/dotfiles/profile"
    if [[ -r $file && $(<"$file") == work ]]; then mode=work; fi
    if [[ -f ${CODEX_HOME:-$HOME/.codex}/$mode.config.toml ]]; then
        _dotfiles_codex "$mode" "$@"
    else
        command codex "$@"
    fi
}

_dotfiles_codex() {
    local mode=$1 arg
    shift
    # Profiles require embedded mode. Request it explicitly to avoid the fallback warning.
    local -a profile_args=(--profile "$mode") daemon_args=(--no-daemon)
    # Codex rejects --profile on account, plugin and CLI management commands.
    local -i i=0 found=0
    for arg in "$@"; do
        (( ++i ))
        case $arg in
            --) break ;;
            -p|--profile|--profile=*|-p?*) profile_args=() ;;
            --no-daemon) daemon_args=() ;;
        esac
        if (( found )); then continue; fi
        case $arg in
            -*) continue ;;
            agents|login|logout|plugin|app-server|remote-control|completion|update|doctor|exec-server|migrate-rollouts|features|help)
                command codex "$@"; return ;;
            debug) if [[ ${argv[i+1]:-} != prompt-input ]]; then command codex "$@"; return; fi ;;
        esac
        found=1
    done
    command codex "${daemon_args[@]}" "${profile_args[@]}" "$@"
}

# Evals
eval "$(direnv hook zsh)"
