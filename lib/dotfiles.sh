dotfiles() {
    local profile=desktop
    if [[ $device == laptop ]]; then profile=laptop; fi
    if "$dry" && { ! command -v python3 >/dev/null || ! command -v stow >/dev/null; }; then
        log CHECK "Configuration preview requires python and stow"
        return 42
    fi
    stow_layout
    python3 lib/links.py "$work/layout" "$profile" "$dry" | tee -a "$work/events"
}

app_settings() {
    python3 lib/app_settings.py "$dry" | tee -a "$work/events"
}
