unit_state() {
    local state
    state=$(systemctl show --property=LoadState --value "$1")
    if [[ $state == not-found ]]; then echo not-found; return; fi
    systemctl show --property=UnitFileState --value "$1"
}

ensure_service() {
    local unit=$1 state active=false
    state=$(unit_state "$unit")
    local detail=$state
    if [[ ${2:-} == start ]]; then
        if systemctl is-active --quiet "$unit"; then
            active=true
            detail+=' · active'
        else
            detail+=' · inactive'
        fi
    fi
    log INFO "$unit · $detail"
    if [[ $state != enabled && $state != static ]]; then
        change ENABLE "$unit" admin systemctl enable "$unit"
    fi
    if [[ ${2:-} == start ]] && ! "$active"; then
        change START "$unit" admin systemctl start "$unit"
    fi
    if ! "$dry"; then
        [[ $(unit_state "$unit") =~ ^(enabled|static)$ ]]
        if [[ ${2:-} == start ]]; then systemctl is-active --quiet "$unit"; fi
    fi
}

services() {
    local unit
    for unit in docker cups libvirtd virtlogd; do ensure_service "$unit.service" start; done
    if [[ $device == vm ]]; then ensure_service qemu-guest-agent.service; fi
    if [[ $profile == work ]]; then ensure_service warp-svc.service start; fi
    if "$nvidia"; then ensure_service nvidia-persistenced.service; fi
}

git_settings() {
    log INFO "Global user.name, user.email and push.autoSetupRemote"
    local pair
    for pair in 'user.name=Daniel Martínez Sánchez' 'user.email=danielmartinezsanchez2012@gmail.com' push.autoSetupRemote=true; do
        if [[ $(git config --global --get "${pair%%=*}") != "${pair#*=}" ]]; then
            change CONFIGURE "${pair%%=*}" git config --global --replace-all "${pair%%=*}" "${pair#*=}"
        fi
    done
}

directories() {
    local dir
    local -a folders=(Downloads Documents Pictures Music Videos Projects)
    log INFO "Home folders: ${folders[*]}"
    for dir in "${folders[@]}"; do
        dir="$HOME/$dir"
        if [[ ! -d $dir ]]; then change CREATE "$dir" mkdir -p "$dir"; fi
    done
    if [[ ! -e $HOME/.config/user-dirs.dirs ]]; then
        change CONFIGURE 'XDG directories' xdg-user-dirs-update
    fi
    python3 lib/thunar_bookmarks.py "$dry" "${folders[@]}" | events
}

groups_and_shell() {
    local user memberships group
    user=$(id -un)
    log INFO "$user · video, audio, lp, scanner, input, docker, libvirt · /usr/bin/zsh"
    memberships=" $(id -nG "$user") "
    for group in video audio lp scanner input docker libvirt; do
        if [[ $memberships != *" $group "* ]]; then
            change ADD "$user to $group (log in again)" admin usermod -aG "$group" "$user"
        fi
    done
    if [[ $(getent passwd "$user" | cut -d: -f7) != /usr/bin/zsh ]]; then
        change CONFIGURE 'Zsh (log in again)' admin usermod -s /usr/bin/zsh "$user"
    fi
}

system_files() {
    local file dest tmp files=(replace/etc/*/*)
    log INFO "${#files[@]} files under /etc and /var/cache/tuigreet permissions"
    for file in "${files[@]}"; do
        dest=${file#replace}
        if [[ -e $dest && ! -r $dest ]] && "$dry"; then log CHECK "$dest (requires sudo)"; continue; fi
        if [[ -r $dest ]]; then
            if cmp -s "$file" "$dest" && [[ $(stat -c %u:%g:%a "$dest") == 0:0:644 ]]; then continue; fi
        elif [[ -e $dest ]] && admin cmp -s "$file" "$dest"; then continue
        fi
        log OVERWRITE "$dest"
        if ! "$dry"; then
            admin mkdir -p "$(dirname "$dest")"
            tmp=$(admin mktemp "$dest.XXXXXX")
            admin install -m 0644 "$file" "$tmp"
            admin mv -fT "$tmp" "$dest"
            admin cmp "$dest" "$file"
        fi
    done
    if [[ $(stat -c %U:%G:%a /var/cache/tuigreet 2>/dev/null) != greeter:greeter:755 ]]; then
        change CONFIGURE tuigreet admin install -d -o greeter -g greeter -m 0755 /var/cache/tuigreet
    fi
    ensure_service greetd.service
}

virtualization() {
    local info
    if ! info=$(virsh -c qemu:///system net-info default 2>/dev/null </dev/null); then
        if "$dry"; then log CHECK 'libvirt network (requires sudo)'; return; fi
        info=$(admin virsh -c qemu:///system net-info default)
    fi
    log INFO "Default network · $(awk '/^(Active|Autostart):/{printf "%s %s ",$1,$2}' <<< "$info")"
    if ! grep -Eq '^Autostart: +yes' <<< "$info"; then
        change ENABLE 'libvirt default network' admin virsh -c qemu:///system net-autostart default
    fi
    if ! grep -Eq '^Active: +yes' <<< "$info"; then
        change START 'libvirt default network' admin virsh -c qemu:///system net-start default
    fi
}

limine() {
    local file=/boot/limine.conf
    if [[ ! -r $file ]]; then
        if "$dry"; then log CHECK 'Limine (requires sudo)'; return; fi
        admin true
        if ! admin test -f "$file"; then log INFO "$file absent"; return; fi
        admin cat "$file" > "$work/limine"
    else
        cp "$file" "$work/limine"
    fi
    log INFO "$file · target timeout 1 second"
    if grep -Eq '^\s*timeout:\s*1\s*$' "$work/limine"; then return; fi
    if grep -Eq '^\s*timeout:' "$work/limine"; then
        change CONFIGURE Limine admin sed -i 's/^\s*timeout:.*/timeout: 1/' "$file"
    else
        change CONFIGURE Limine admin sed -i "\$a timeout: 1" "$file"
    fi
}
