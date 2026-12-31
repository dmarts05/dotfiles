missing_packages() {
    local name member
    local -A installed=()
    local -a members
    pacman -Qq > "$work/installed"
    while read -r name; do installed[$name]=1; done < "$work/installed"
    missing=()
    for name in "$@"; do
        [[ -z ${installed[$name]:-} ]] || continue
        if pacman -T "$name" >/dev/null; then continue; fi
        mapfile -t members < <(pacman -Sgq "$name" 2>/dev/null || :)
        for member in "${members[@]:-$name}"; do
            if [[ -z ${installed[$member]:-} ]]; then
                missing+=("$member")
                installed[$member]=1
            fi
        done
    done
}
packages() {
    local -a wanted missing
    local -a manifests=(packages.txt)
    if [[ $profile == work ]]; then manifests+=(packages-work.txt); fi
    local -a extras=(base-devel git wget curl paru)
    if [[ $device == vm ]]; then extras+=(qemu-guest-agent spice-vdagent xf86-video-qxl); fi
    if "$nvidia"; then
        extras+=(nvidia-open nvidia-utils nvidia-settings libva-nvidia-driver nvidia-container-toolkit)
    fi
    printf '%s\n' "${extras[@]}" > "$work/extras"
    awk '{sub(/#.*/, ""); if (NF && !seen[$1]++) print $1}' \
        "${manifests[@]}" "$work/extras" > "$work/requests"
    mapfile -t wanted < "$work/requests"
    log INFO "Package lists · ${manifests[*]}"
    if ! pacman-conf --repo-list | grep -x multilib >/dev/null; then
        grep -Eq '^#[[:space:]]*\[multilib\]' /etc/pacman.conf
        change ENABLE multilib admin sed -i '/^#\s*\[multilib\]/,/^#\s*Include/s/^#\s*//' /etc/pacman.conf
        if ! "$dry"; then pacman-conf --repo-list | grep -x multilib >/dev/null; fi
        change UPGRADE 'Synchronize new repository' admin pacman -Syu --noconfirm
    fi
    if ! command -v paru >/dev/null; then
        change INSTALL paru admin pacman -S --needed --noconfirm paru base-devel git
    fi
    missing_packages "${wanted[@]}"
    log INFO "${#wanted[@]} package requests · ${#missing[@]} missing · NVIDIA drivers: $nvidia"
    if (("${#missing[@]}")) || "$upgrade"; then
        if ! "$dry"; then admin true; fi
        local -a options=(--needed --noconfirm --skipreview --noupgrademenu)
        if "$unattended"; then options+=(--sudo 'sudo' --sudoflags=-n); fi
        if "$upgrade"; then change UPGRADE packages paru -Syu "${options[@]}" </dev/null; fi
        if (("${#missing[@]}")); then
            change INSTALL "${missing[*]}" paru -S "${options[@]}" "${missing[@]}" </dev/null
        fi
        if ! "$dry"; then
            missing_packages "${wanted[@]}"
            (("${#missing[@]}" == 0))
        fi
    fi
}
