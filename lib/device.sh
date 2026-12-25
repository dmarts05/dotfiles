detect_device() {
    if [[ -z $device ]]; then
        if systemd-detect-virt --vm --quiet; then
            device=vm
        elif [[ $(cat /sys/class/dmi/id/chassis_type 2>/dev/null || :) =~ ^(8|9|10|14|30|31|32)$ ]] ||
             compgen -G '/sys/class/power_supply/BAT*' >/dev/null; then
            device=laptop
        else
            device=desktop
        fi
    fi
    case $device in desktop|laptop|vm) ;; *) usage; exit 2 ;; esac
    nvidia=false
    if [[ $device != vm ]] && grep -qsx 0x10de /sys/class/drm/card*/device/vendor; then
        nvidia=true
    fi
    log PROFILE "$device"
}
