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
                    [--only packages|applications|system|dotfiles|appearance]'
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
case $section in all|packages|applications|system|dotfiles|appearance) ;; *) usage; exit 2 ;; esac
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
heading
if [[ $section == all || $section == packages ]]; then task packages 'System packages'; fi
if [[ $section == all || $section == applications ]]; then
    task sunbird 'Sunbird and Discord Phoenix'
    task codex_cli 'Codex CLI'
fi
if [[ $section == all || $section == dotfiles ]]; then
    task dotfiles 'Dotfile links'
    if [[ $last_result == 0 ]]; then
        task app_settings 'Application appearance'
        task hypr_plugin 'Hyprland workspace plugin'
    else
        skipped=2
        ((total+=skipped))
        printf '    %sSkipped%s appearance and Hyprland plugin because dotfiles are incomplete.\n' "$yellow" "$reset"
    fi
elif [[ $section == appearance ]]; then
    task app_settings 'Application appearance'
fi
if [[ $section == all || $section == system ]]; then
    task git_settings 'Git identity and push defaults'
    task directories 'Home folders and Thunar bookmarks'
    task groups_and_shell 'Group membership and login shell'
    task services 'System services'
    task system_files 'System configuration and login manager'
    task virtualization 'Libvirt networking'
    task limine 'Limine boot timeout'
    if [[ $device == laptop ]]; then task laptop_power 'Laptop power management'; fi
fi
summary
if ((failures)); then exit 1; fi
if ((conflicts)); then exit 2; fi
