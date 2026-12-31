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
    log INFO "Hyprland $version · split-monitor-workspaces $branch"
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

# A reload during link migration can leave Hyprland using fallback modes
# even after the profile is readable again.
check_monitor_profile() {
    local errors
    if [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || ! command -v hyprctl >/dev/null; then
        return 0
    fi
    if ! errors=$(hyprctl configerrors 2>/dev/null); then
        log CHECK "Cannot query the active session. Check with hyprctl configerrors."
        return
    fi
    if [[ $errors == *"module 'monitors' not found"* ]]; then
        if "$dry"; then
            log CHECK "Hyprland could not load monitors.lua. Run hyprctl reload after linking."
            return
        fi
        [[ -r $HOME/.config/hypr/monitors.lua ]]
        change RELOAD "Retry loading monitors.lua in Hyprland" hyprctl reload
        errors=$(hyprctl configerrors)
    fi
    if [[ $errors =~ [^[:space:]] ]]; then
        log CHECK "Hyprland reports configuration errors. Inspect with hyprctl configerrors."
    else
        log INFO "Hyprland reports no configuration errors"
    fi
}
