hypr_plugin() {
    local path="$HOME/.config/hypr/plugins/split-monitor-workspaces"
    local remote=https://github.com/zjeffer/split-monitor-workspaces
    local version branch
    version=$(pacman -Q hyprland | cut -d' ' -f2)
    if [[ ! $version =~ ^([0-9]+\.[0-9]+)\. ]]; then
        log WARN "Unknown Hyprland version $version"
        return 42
    fi
    branch="release/${BASH_REMATCH[1]}.x"
    if [[ -d $path/.git ]]; then
        if [[ $(git -C "$path" branch --show-current) == "$branch" ]] && ! "$upgrade"; then return; fi
        if [[ -n $(git -C "$path" status --porcelain) ]]; then
            log WARN "Local plugin changes in $path"
            return 42
        fi
    fi
    log UPDATE "$path ($branch)"
    if "$dry"; then return; fi
    if ! git ls-remote --exit-code --heads "$remote" "$branch" >/dev/null; then
        log WARN "Cannot verify upstream support for $version"
        return 42
    fi
    if [[ ! -d $path/.git ]]; then
        git clone --branch "$branch" "$remote" "$path"
    else
        git -C "$path" fetch origin "refs/heads/$branch:refs/remotes/origin/$branch"
        git -C "$path" checkout "$branch"
        git -C "$path" merge --ff-only "origin/$branch"
    fi
    [[ $(git -C "$path" branch --show-current) == "$branch" ]]
}
