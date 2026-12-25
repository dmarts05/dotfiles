#!/usr/bin/env bash
# CachyOS workstation bootstrap and reconciliation.
set -euo pipefail
root=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
cd "$root"
dry=false
upgrade=false
unattended=false
section=all
device=
usage() {
    echo 'Usage: ./install.sh [--dry-run] [--non-interactive] [--upgrade]
                    [--device desktop|laptop|vm]
                    [--only packages|applications|system|dotfiles]'
}

while (($#)); do
    case $1 in
        --dry-run) dry=true ;;
        --non-interactive) unattended=true ;;
        --upgrade) upgrade=true ;;
        --only) section=${2:?Missing section}; shift ;;
        --device) device=${2:?Missing profile}; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done
case $section in all|packages|applications|system|dotfiles) ;; *) usage; exit 2 ;; esac
if ((EUID == 0)); then echo 'Run as your regular user.' >&2; exit 1; fi
export GIT_TERMINAL_PROMPT=0 LC_ALL=C
exec 9< "$HOME"
flock -n 9 || { echo 'Another installation is running.' >&2; exit 1; }
source lib/common.sh
source lib/device.sh
source lib/packages.sh
source lib/applications.sh
source lib/system.sh
source lib/migrations.sh
source lib/dotfiles.sh
source lib/hyprland.sh
trap cleanup EXIT
trap 'exit 130' INT TERM
detect_device
if [[ $section == all || $section == packages ]]; then task packages; fi
if [[ $section == all || $section == applications ]]; then
    task sunbird
    task codex_cli
fi
if [[ $section == all || $section == dotfiles ]]; then
    task dotfiles
    if [[ $last_result == 0 ]]; then
        task app_settings
        task hypr_plugin
    fi
fi
if [[ $section == all || $section == system ]]; then
    for operation in git_settings directories groups_and_shell services system_files virtualization limine; do
        task "$operation"
    done
    if [[ $device == laptop ]]; then task laptop_power; fi
fi
awk -F '[][]' '/^\[/{count[$2]++} END{for (key in count) print key, count[key]}' "$work/events"
if ((failures)); then exit 1; fi
if ((conflicts)); then exit 2; fi
