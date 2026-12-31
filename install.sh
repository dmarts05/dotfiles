#!/usr/bin/env bash
# CachyOS workstation bootstrap and reconciliation.
set -euo pipefail
root=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
invocation_dir=$PWD
cd "$root"
dry=false
upgrade=false
unattended=false
section=all
device=
profile_file="$HOME/.config/dotfiles/profile"
profile=
archive=
transfer=
usage() {
    echo 'Usage: ./install.sh [--dry-run] [--non-interactive] [--upgrade]
                    [--work|--personal] [--import-codex-work FILE]
                    [--device desktop|laptop|vm]
                    [--only packages|applications|system|dotfiles|appearance|codex]
       ./install.sh --export-codex-work FILE [--dry-run]
       ./install.sh --export-helium FILE [--dry-run]
       ./install.sh --import-helium FILE [--dry-run] (replaces all profiles)'
}

while (($#)); do
    case $1 in
        --work|--personal)
            [[ -z $profile ]] || { usage >&2; exit 2; }
            profile=${1#--} ;;
        --export-codex-work|--import-codex-work|--export-helium|--import-helium)
            [[ -z $transfer ]] || { usage >&2; exit 2; }
            transfer=${1%%-codex-work}
            archive=${2:?Missing archive path}
            if [[ $archive == -* ]]; then usage >&2; exit 2; fi
            if [[ $archive != /* ]]; then archive="$invocation_dir/$archive"; fi
            shift ;;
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
case $section in all|packages|applications|system|dotfiles|appearance|codex) ;; *) usage; exit 2 ;; esac
if [[ $transfer == --export || $transfer == *-helium ]] &&
    [[ -n $profile || $section != all || $upgrade == true || -n $device ]]; then
    usage >&2; exit 2
fi
if [[ $transfer == *-helium ]]; then
    section=${transfer#--}
fi
if [[ -n $transfer ]] && "$unattended" && { ! "$dry" || [[ $transfer == --import* ]]; }; then
    echo 'Encrypted backups require an interactive passphrase.' >&2
    exit 2
fi
save_mode=true
if [[ -z $profile ]]; then
    if [[ $section != all ]]; then save_mode=false; fi
    profile=personal
    if [[ -f $profile_file ]]; then profile=$(<"$profile_file"); fi
fi
case $profile in work|personal) ;; *) echo "Invalid mode in $profile_file" >&2; exit 2 ;; esac
if [[ $transfer == --import && ( $profile != work || ! $section =~ ^(all|codex)$ ) ]]; then
    echo "Use --work with --import-codex-work and optionally --only codex." >&2
    exit 2
fi
if ((EUID == 0)); then echo 'Run as your regular user.' >&2; exit 1; fi
export GIT_TERMINAL_PROMPT=0 LC_ALL=C
exec 9< "$HOME"
flock -n 9 || { echo 'Another installation is running.' >&2; exit 1; }
source lib/common.sh
source lib/device.sh
source lib/profiles.sh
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
if [[ $transfer == *-helium ]]; then
    helium_transfer() {
        python3 -Bu lib/helium.py "${transfer%-helium}" "$archive" "$dry" | events
    }
    task helium_transfer "Helium ${section%-helium}"
    summary
    exit "$last_result"
fi
if [[ $transfer == --export ]]; then
    task codex_profiles 'Export private Codex settings'
    summary
    exit "$last_result"
fi
if [[ $section == all || $section == packages ]]; then
    task packages 'System packages'
fi
if [[ $section == all || $section == codex || $section == dotfiles ]]; then
    task codex_profiles 'Codex profiles'
fi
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
if "$save_mode" && (( !failures && !conflicts )) && [[ ! -f $profile_file || $(<"$profile_file") != "$profile" ]]; then
    task save_profile 'Installer mode'
fi
summary
if ((failures)); then exit 1; fi
if ((conflicts)); then exit 2; fi
