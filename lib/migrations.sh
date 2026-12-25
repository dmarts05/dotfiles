# Build an isolated, unfolded Stow layout. Only tracked files from this
# layout may be published, even when old folded directories contain data.
stow_layout() {
    local -a packages=()
    local path
    for path in stow/* stow/.zsh stow/.zshrc; do
        [[ -d $path && $path != stow/spotify-launcher.conf ]] || continue
        packages+=("${path#stow/}")
    done
    mkdir "$work/layout"
    stow --no-folding --ignore='^\.config/(uwsm/env|hypr/monitors\.lua)$' --ignore='^\.config/hypr/plugins($|/)' \
        --dir="$root/stow" --target="$work/layout" "${packages[@]}"
}
