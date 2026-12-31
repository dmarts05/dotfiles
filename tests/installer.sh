#!/usr/bin/env bash
# Run as a regular user. All writes go to a disposable home.
set -euo pipefail
cd "$(dirname "$0")/.."
export HOME
HOME=$(mktemp -d)
trap 'rm -rf -- "$HOME"' EXIT
export PATH="$HOME/bin:$PATH"
mkdir -p "$HOME/bin" "$HOME/.config/spotifast" "$HOME/.config/hypr"
settings="$HOME/.config/spotifast/settings.json"
printf '{"private":"keep-me"}\n' > "$settings"
cat > "$HOME/bin/pgrep" <<'STUB'
#!/usr/bin/env bash
if [[ ${RUNNING:-} == "${!#}" ]]; then echo 123; else exit 1; fi
STUB
chmod +x "$HOME/bin/pgrep"

appearance() {
    ./install.sh --only appearance "$@" > "$HOME/output" 2>&1
}
expect() {
    grep -Fq "$1" "$HOME/output" || { cat "$HOME/output"; exit 1; }
}

appearance --dry-run
expect 'Planned 1'
[[ ! -e $HOME/.config/zapfast/settings.json ]]
RUNNING=spotifast appearance
expect 'PID 123'
expect 'Deferred 1'
expect 'Conflicts 0'
expect './install.sh --only appearance'
[[ $(cat "$settings") == '{"private":"keep-me"}' ]]
[[ -s $HOME/.config/zapfast/settings.json ]]
appearance
expect 'Changed 1'
grep -q keep-me "$settings"
if grep -q keep-me "$HOME/output"; then exit 1; fi
appearance
expect 'Up to date 1'
printf 'invalid' > "$settings"
status=0
appearance || status=$?
[[ $status == 1 && $(cat "$settings") == invalid ]]
expect 'Failed 1'
expect 'lib/dotfiles.sh:'

source lib/hyprland.sh
export HYPRLAND_INSTANCE_SIGNATURE=test
touch "$HOME/.config/hypr/monitors.lua"
hyprctl() {
    case $1 in
        configerrors) if [[ ! -e $HOME/reloaded ]]; then echo "module 'monitors' not found"; fi ;;
        reload) touch "$HOME/reloaded" ;;
    esac
}
(
    source lib/common.sh
    trap cleanup EXIT
    dry=true
    task check_monitor_profile 'Monitor preview'
    [[ ! -e $HOME/reloaded && $unchecked == 1 ]]
    dry=false
    task check_monitor_profile 'Monitor apply'
    [[ -e $HOME/reloaded && $changed == 1 ]]
    conflict() { return 42; }
    task conflict 'Conflict'
    [[ $conflicts == 1 && $failures == 0 ]]
)

(
    source lib/common.sh
    source lib/system.sh
    trap cleanup EXIT
    export XDG_CONFIG_HOME="$HOME/GTK config"
    bookmarks="$XDG_CONFIG_HOME/gtk-3.0/bookmarks"
    touch "$HOME/.config/user-dirs.dirs"
    dry=true
    task directories 'Preview shortcuts'
    [[ ! -e $bookmarks && ! -d $HOME/Downloads ]]
    dry=false
    task directories 'Create shortcuts'
    printf 'file://%s\n' "$HOME"/{Downloads,Documents,Pictures,Music,Videos,Projects} > "$HOME/expected"
    cmp "$HOME/expected" "$bookmarks"

    printf 'file:///tmp Custom\nfile://%s/Projects/ Work' "$HOME" > "$bookmarks"
    cp "$bookmarks" "$HOME/custom"
    printf '\n' >> "$HOME/custom"
    head -5 "$HOME/expected" >> "$HOME/custom"
    task directories 'Merge shortcuts'
    task directories 'Repeat shortcut sync'
    cmp "$HOME/custom" "$bookmarks"
    [[ $failures == 0 && $current == 1 && $changed == 3 ]]
)
