work=$(mktemp -d)
cleanup() {
    rm -rf -- "$work"
}

bold= reset= green= yellow= red= cyan=
if [[ -t 1 && ${TERM:-} != dumb && ! -v NO_COLOR ]]; then
    bold=$'\e[1m' reset=$'\e[0m'
    green=$'\e[32m' yellow=$'\e[33m' red=$'\e[31m' cyan=$'\e[36m'
fi

milliseconds() {
    local now=${EPOCHREALTIME/./}
    printf '%d' "$((now / 1000))"
}

started=$(milliseconds)
total=0 current=0 changed=0 deferred=0 conflicts=0 failures=0 unchecked=0 skipped=0
changes_label=Changed
heading() {
    local mode=Apply
    if "$dry"; then mode='Dry run'; changes_label='Planned'; fi
    if "$upgrade"; then mode+=' + upgrades'; fi
    printf '\n%sCachyOS  /  %s  /  %s%s    %s  |  %s  |  %s\n' "$bold" "$device" "$profile" "$reset" "$mode" "$section" "$(date '+%F %T %Z')"
}

log() {
    local kind=$1 color=$cyan
    case $kind in
        INFO) color=$reset ;;
        WARN) color=$yellow ;;
        CHECK|DEFER) color=$yellow; : > "$work/$total.$kind" ;;
        ERROR|RECOVER) color=$red ;;
        *) : > "$work/$total.action" ;;
    esac
    local label=${kind,,}
    printf '    %s%-10s%s %s\n' "$color" "${label^}" "$reset" "$2"
}

# Python helpers emit one tagged event per line.
events() {
    local line
    while IFS= read -r line; do
        if [[ $line =~ ^\[([A-Z]+)\][[:space:]](.*)$ ]]; then
            log "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        else
            printf '    %s\n' "$line"
        fi
    done
}

change() {
    log "$1" "$2"
    shift 2
    if ! "$dry"; then "$@"; fi
}
admin() {
    if [[ ! -e $work/auth ]]; then
        if [[ -e $work/auth_failed ]]; then
            echo "Administrator authentication unavailable." >&2
            return 1
        fi
        local -a options=(-v)
        if "$unattended"; then options+=(-n); fi
        if ! sudo "${options[@]}"; then
            touch "$work/auth_failed"
            return 1
        fi
        touch "$work/auth"
    fi
    sudo -n "$@"
}
# Nested functions and pipelines can trigger the same error more than once.
task_error() {
    if (( $1 != 42 )) && [[ ! -e $work/$total.error ]]; then
        : > "$work/$total.error"
        log ERROR "$2:$3 in $4" >&2
    fi
}

# Keep errexit active inside each task, including failures in pipelines.
task() {
    local operation=$1 title=$2 start result color=$green
    printf '\n%s%02d  %s%s\n' "$bold" "$((++total))" "$title" "$reset"
    start=$(milliseconds)
    set +e
    (
        set -Ee
        trap 'task_error "$?" "${BASH_SOURCE[0]}" "$LINENO" "${FUNCNAME[0]}"' ERR
        "$operation"
    )
    last_result=$?
    set -e
    case $last_result in
        0)
            if [[ -e $work/$total.DEFER ]]; then
                result=Deferred color=$yellow; ((++deferred))
            elif [[ -e $work/$total.CHECK ]]; then
                result='Partial check' color=$yellow; ((++unchecked))
            elif [[ -e $work/$total.action ]]; then
                result=$changes_label; ((++changed))
            else
                result='Up to date'; ((++current))
            fi ;;
        42) result=Conflict color=$yellow; ((++conflicts)) ;;
        *) result="Failed (exit $last_result)" color=$red; ((++failures)) ;;
    esac
    local elapsed=$(( $(milliseconds) - start ))
    printf '    %s%s%s  ·  %d.%03ds\n' "$color" "$result" "$reset" "$((elapsed/1000))" "$((elapsed%1000))"
}

summary() {
    local elapsed=$(( $(milliseconds) - started ))
    local noun=tasks
    if ((total == 1)); then noun=task; fi
    printf '\n%sSummary  /  %d %s in %d.%03ds%s\n' "$bold" "$total" "$noun" "$((elapsed/1000))" "$((elapsed%1000))" "$reset"
    printf '    Up to date %d   %s %d   Deferred %d   Partial checks %d\n' "$current" "$changes_label" "$changed" "$deferred" "$unchecked"
    printf '    Skipped %d   Conflicts %d   Failed %d\n' "$skipped" "$conflicts" "$failures"
    if compgen -G "$work/*.DEFER" >/dev/null; then
        printf '    %sClose the listed apps, then run ./install.sh --only appearance%s\n' "$yellow" "$reset"
    fi
    if "$dry"; then printf '    Dry run complete. No changes applied.\n'; fi
}
