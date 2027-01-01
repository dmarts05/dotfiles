#!/usr/bin/env bash
# Requires the base package python-tomlkit. Never access the caller's Codex state.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp/source" PATH="$tmp/bin:$PATH"
unset CODEX_HOME
mkdir -p "$HOME/.codex/skills/demo" "$tmp/bin"
mode="$HOME/.config/dotfiles/profile"
bundle="$tmp/private archive.tar.zst.age"
run() {
    ./install.sh --non-interactive "$@" > "$tmp/log" 2>&1 || { cat "$tmp/log"; return 1; }
}
reject() {
    if ./install.sh "$@" > "$tmp/log" 2>&1; then echo "Unexpected success: $*"; exit 1; fi
}
cat > "$HOME/.codex/config.toml" <<'CONFIG'
# preserve this comment
model = "custom"
[projects."/tmp/example"]
trust_level = "trusted"
[plugins."sample@local"]
enabled = true
[mcp_servers.foo]
url = "https://example.org/mcp"
[mcp_servers.foo.http_headers]
Authorization = "do-not-export"
[[skills.config]]
name = "disabled"
enabled = false
CONFIG
echo 'do-not-export' > "$HOME/.codex/auth.json"
echo 'do-not-export' > "$HOME/.codex/skills/demo/.env"
echo 'Example' > "$HOME/.codex/skills/demo/SKILL.md"
cp "$HOME/.codex/config.toml" "$tmp/original"
reject --work --personal
reject --personal --import-codex-work "$bundle"
run --work --only codex --dry-run
[[ ! -e $mode && ! -e $HOME/.codex/personal.config.toml ]]
cmp "$tmp/original" "$HOME/.codex/config.toml"
run --work --only codex
[[ $(<"$mode") == work ]]
cmp "$tmp/original" "$HOME"/.local/state/dotfiles/backups/*/config.toml
run --only codex
grep -q 'Up to date 1' "$tmp/log"
grep -q 'preserve this comment' "$HOME/.codex/config.toml"
python3 - <<'PY'
from pathlib import Path
import tomllib
def read(name):
    return tomllib.loads((Path.home()/'.codex'/name).read_text())
shared = read('config.toml')
assert shared['model']=='custom' and shared['tui']['theme']=='gruvbox-dark'
assert 'projects' in shared and 'mcp_servers' not in shared
work = read('work.config.toml')
assert work['plugins']['sample@local']['enabled'] and 'foo' in work['mcp_servers']
personal = read('personal.config.toml')
assert not personal['features']['apps'] and not personal['features']['hooks']
assert not personal['plugins']['_default']['enabled']
assert not personal.get('mcp_servers')
assert personal['skills']['config'][0]['enabled'] is False
PY

# Use the actual functions with a recording executable.
sed -n '/^codex-work()/,/^# Evals/p' stow/.zshrc/.zshrc > "$tmp/functions"
printf '#!/bin/sh\nprintf "<%%s>" "$@"\n' > "$tmp/bin/codex"
chmod +x "$tmp/bin/codex"
check_shell() {
    zsh -f -c 'source "$1"; shift; "$@"' test "$tmp/functions" "$@"
}
[[ $(check_shell codex exec 'a b') == '<--no-daemon><--profile><work><exec><a b>' ]]
[[ $(check_shell codex-personal) == '<--no-daemon><--profile><personal>' ]]
[[ $(check_shell codex -p custom) == '<--no-daemon><-p><custom>' ]]
[[ $(check_shell codex --profile=custom --no-daemon) == '<--profile=custom><--no-daemon>' ]]
[[ $(check_shell codex --no-daemon) == '<--profile><work><--no-daemon>' ]]
[[ $(check_shell codex login status) == '<login><status>' ]]
[[ $(check_shell codex-work features list) == '<features><list>' ]]
[[ $(check_shell codex-personal exec login) == '<--no-daemon><--profile><personal><exec><login>' ]]
run --personal --only codex
[[ $(<"$mode") == personal && $(check_shell codex) == '<--no-daemon><--profile><personal>' ]]
[[ $(check_shell codex-work) == '<--no-daemon><--profile><work>' ]]
run --export-codex-work "$bundle" --dry-run
[[ ! -e $bundle ]]
reject --non-interactive --export-codex-work "$bundle"
reject --non-interactive --work --only codex --import-codex-work "$bundle"
reject --export-codex-work "$PWD/secret.tar.zst.age" --dry-run
export HOME="$tmp/destination"
mkdir "$HOME"
run --only codex --dry-run
grep -q 'Default Zsh profile · personal' "$tmp/log"
run --work --only codex
# Broken local configuration must survive intact and must not switch modes.
echo 'invalid = [' > "$HOME/.codex/config.toml"
reject --personal --only codex
[[ $(<"$HOME/.codex/config.toml") == 'invalid = [' ]]
[[ $(<"$HOME/.config/dotfiles/profile") == work ]]

(
    source lib/system.sh
    source lib/packages.sh
    work=$tmp
    dry=true upgrade=false unattended=true
    log() { :; }
    pacman-conf() { echo multilib; }
    paru() { return 1; }
    missing_packages() { missing=(); printf '%s\n' "$@" > "$tmp/packages"; }
    ensure_service() { echo "$*"; }
    for profile in personal work; do
        for device in desktop laptop vm; do
            nvidia=false
            if [[ $device == desktop ]]; then nvidia=true; fi
            packages
            services > "$tmp/services"
            grep -qx tailscale "$tmp/packages"
            grep -qx age "$tmp/packages"
            grep -qx zstd "$tmp/packages"
            grep -qx gopls "$tmp/packages"
            [[ -z $(sort "$tmp/packages" | uniq -d) ]]
            if grep -q tailscale "$tmp/services"; then exit 1; fi
            if [[ $profile == work ]]; then
                grep -qx 'warp-svc.service start' "$tmp/services"
                grep -qx azure-kubelogin "$tmp/packages"
            elif grep -q warp "$tmp/packages" "$tmp/services"; then exit 1; fi
            if "$nvidia"; then grep -qx nvidia-container-toolkit "$tmp/packages"
            elif grep -q nvidia "$tmp/packages"; then exit 1; fi
            if [[ $device == vm ]]; then grep -qx qemu-guest-agent "$tmp/packages"; fi
        done
    done
)
echo "Profile tests passed"
