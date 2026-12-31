save_profile() {
    local staged
    log CONFIGURE "$profile · $profile_file"
    if "$dry"; then return; fi
    mkdir -p "${profile_file%/*}"
    staged=$(mktemp "$profile_file.XXXXXX")
    printf '%s\n' "$profile" > "$staged"
    mv -fT "$staged" "$profile_file"
}

codex_profiles() {
    local -a options=()
    if "$dry"; then options+=(--dry-run); fi
    if [[ -n $transfer ]]; then options+=("$transfer" "$archive"); fi
    if [[ $transfer != --export ]]; then log INFO "Default Zsh profile · $profile"; fi
    python3 -Bu lib/codex_profiles.py "${options[@]}" | events
}
