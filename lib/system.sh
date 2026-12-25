unit_state() {
    local state
    state=$(systemctl show --property=LoadState --value "$1")
    if [[ $state == not-found ]]; then echo not-found; return; fi
    systemctl show --property=UnitFileState --value "$1"
}

ensure_service() {
    local unit=$1 state
    state=$(unit_state "$unit")
    if [[ $state != enabled && $state != static ]]; then
        change ENABLE "$unit" admin systemctl enable "$unit"
    fi
    if [[ ${2:-} == start ]] && ! systemctl is-active --quiet "$unit"; then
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
    if "$nvidia"; then ensure_service nvidia-persistenced.service; fi
}

git_settings() {
    local pair
    for pair in 'user.name=Daniel Martínez Sánchez' 'user.email=danielmartinezsanchez2012@gmail.com' push.autoSetupRemote=true; do
        if [[ $(git config --global --get "${pair%%=*}") != "${pair#*=}" ]]; then
            change CONFIGURE "${pair%%=*}" git config --global --replace-all "${pair%%=*}" "${pair#*=}"
        fi
    done
}

directories() {
    local dir
    for dir in "$HOME"/{Documents,Downloads,Pictures,Videos,Music,Projects}; do
        if [[ ! -d $dir ]]; then change CREATE "$dir" mkdir -p "$dir"; fi
    done
    if [[ ! -e $HOME/.config/user-dirs.dirs ]]; then
        change CONFIGURE 'XDG directories' xdg-user-dirs-update
    fi
}

groups_and_shell() {
    local user memberships group
    user=$(id -un)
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
    local file dest tmp
    for file in replace/etc/*/*; do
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
        if ! admin test -f "$file"; then return; fi
        admin cat "$file" > "$work/limine"
    else
        cp "$file" "$work/limine"
    fi
    if grep -Eq '^\s*timeout:\s*1\s*$' "$work/limine"; then return; fi
    if grep -Eq '^\s*timeout:' "$work/limine"; then
        change CONFIGURE Limine admin sed -i 's/^\s*timeout:.*/timeout: 1/' "$file"
    else
        change CONFIGURE Limine admin sed -i "\$a timeout: 1" "$file"
    fi
}
