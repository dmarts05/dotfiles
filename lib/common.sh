work=$(mktemp -d)
touch "$work/events"
failures=0
conflicts=0
cleanup() {
    rm -rf -- "$work"
}
log() {
    printf '[%s] %s\n' "$1" "$2" | tee -a "$work/events"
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
# Keep errexit active inside each task, including failures in pipelines.
task() {
    local operation=$1
    set +e
    (
        set -e
        trap 'echo "Failed in $operation at ${BASH_SOURCE[0]}:$LINENO" >&2' ERR
        "$operation"
    )
    last_result=$?
    set -e
    case $last_result in
        0) log OK "$operation" ;;
        42) log CONFLICT "$operation"; ((++conflicts)) ;;
        *) log FAILED "$operation"; ((++failures)) ;;
    esac
}
