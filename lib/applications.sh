sunbird() {
    local launcher="$HOME/.local/bin/sunbird"
    local data="${XDG_DATA_HOME:-$HOME/.local/share}"
    local app="$HOME/.local/opt/discord-phoenix"
    local installer="$work/sunbird.sh"
    if sunbird_ready && ! "$upgrade"; then
        log INFO "Verified launcher, plugin and desktop entry for $app"
        return
    fi
    log INSTALL 'Discord Phoenix / Sunbird'
    if "$dry"; then return; fi
    curl -fsSL --retry 2 -o "$installer" https://assets.sunbird.tools/plugins/install-discord.sh
    if [[ -x $launcher ]] && sunbird_ready; then
        setsid --wait sh "$installer" --update </dev/null
    else
        setsid --wait sh "$installer" </dev/null
    fi
    sunbird_ready
}

sunbird_ready() {
    local executable
    [[ -x $launcher && $launcher -ef $data/sunbird/sunbird &&
       -s $data/sunbird/libphoenix.so && -f $data/applications/sunbird.desktop ]] || return 1
    for executable in "$app/bin/discord-phoenix" "$app/bin/DiscordDevelopment"; do
        if [[ -x $executable ]] && grep -Fxq "discord='$executable'" "$launcher"; then
            grep -Fq "$data/sunbird/sunbird" "$data/applications/sunbird.desktop"
            return
        fi
    done
    return 1
}

codex_cli() {
    local bin_dir="$HOME/.local/bin"
    local installer="$work/codex.sh"
    local action=INSTALL version
    if version=$("$bin_dir/codex" --version 2>/dev/null); then
        log INFO "$version · $bin_dir/codex"
        if ! "$upgrade"; then return; fi
        action=UPGRADE
    fi
    log "$action" 'Codex CLI'
    if "$dry"; then return; fi

    curl -fsSL --retry 2 -o "$installer" https://chatgpt.com/codex/install.sh
    # Zsh manages PATH, so the upstream installer can skip editing shell profiles.
    PATH="$bin_dir:$PATH" CODEX_INSTALL_DIR="$bin_dir" CODEX_NON_INTERACTIVE=1 \
        sh "$installer" </dev/null
    "$bin_dir/codex" --version
}

laptop_power() {
    local bluetooth=/etc/bluetooth/main.conf
    local cpu=auto-cpufreq.service ppd=power-profiles-daemon.service
    local previous_cpu previous_ppd cpu_active=false ppd_active=false binary
    previous_cpu=$(unit_state "$cpu")
    previous_ppd=$(unit_state "$ppd")
    if systemctl is-active --quiet "$cpu"; then cpu_active=true; fi
    if systemctl is-active --quiet "$ppd"; then ppd_active=true; fi
    log INFO "$cpu: $previous_cpu · $ppd: $previous_ppd"
    if ! command -v auto-cpufreq >/dev/null || ! auto-cpufreq --version >/dev/null 2>&1; then
        log INSTALL auto-cpufreq
        if ! "$dry"; then
            git clone --depth=1 https://github.com/AdnanHodzic/auto-cpufreq.git "$work/cpu"
            (cd "$work/cpu" && admin ./auto-cpufreq-installer --install </dev/null)
            hash -r
            auto-cpufreq --version
        fi
    fi
    if [[ $previous_cpu == enabled && $previous_ppd =~ ^(masked|not-found)$ ]] &&
        "$cpu_active" && ! "$ppd_active"; then return; fi
    if ! "$dry"; then
        binary=$(command -v auto-cpufreq)
        admin true
    fi
    switch_power
}

switch_power() (
    if ! "$dry"; then
        if [[ $previous_cpu == not-found && -f $bluetooth ]]; then
            # The upstream daemon installer also changes Bluetooth boot policy.
            admin cat "$bluetooth" > "$work/bluetooth"
        fi
        trap restore_power EXIT
    fi
    if [[ $previous_ppd != not-found && $previous_ppd != masked ]]; then
        change DISABLE "$ppd" admin systemctl disable --now "$ppd"
        change MASK "$ppd" admin systemctl mask "$ppd"
    elif "$ppd_active"; then
        change STOP "$ppd" admin systemctl stop "$ppd"
    fi
    if [[ $previous_cpu == not-found ]]; then
        change INSTALL "$cpu" admin "${binary:-auto-cpufreq}" --install </dev/null
    fi
    restore_bluetooth
    ensure_service "$cpu" start
    if ! "$dry"; then
        [[ $(unit_state "$ppd") =~ ^(masked|not-found)$ ]]
        ! systemctl is-active --quiet "$ppd" || return 1
        trap - EXIT
    fi
)

restore_bluetooth() {
    if [[ -f $work/bluetooth ]] && ! admin cmp -s "$work/bluetooth" "$bluetooth"; then
        admin tee "$bluetooth" < "$work/bluetooth" >/dev/null
    fi
}

restore_power() {
    restore_bluetooth
    set +e
    log RECOVER 'Restoring power management'
    if ! "$cpu_active"; then admin systemctl stop "$cpu"; fi
    if [[ $previous_cpu != enabled ]]; then admin systemctl disable "$cpu"; fi
    if [[ $previous_ppd != not-found && $previous_ppd != masked ]]; then
        admin systemctl unmask "$ppd"
        if [[ $previous_ppd == enabled ]]; then admin systemctl enable "$ppd"; fi
        if "$ppd_active"; then admin systemctl start "$ppd"; fi
    fi
}
