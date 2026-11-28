codecs_host() {
    local skip_player=$1 strict=$2 target_user lock_fd
    shift 2
    validate_host
    if (( EUID != 0 )); then
        provision_as_root install_codecs "$@"
        exit 0
    fi
    target_user=$(resolve_target_user)
    exec {lock_fd}>/run/tw-provision.lock
    flock -n "$lock_fd" || { log_err 'Another provisioning run is active.'; exit 1; }
    provision_codecs "$target_user" "$skip_player" "$strict"
}

codecs_entry() {
    set -Eeuo pipefail
    local skip_player=false strict=false flag codec_color=false
    if [[ -z ${NO_COLOR+x} && -t 1 ]]; then codec_color=true; fi
    for flag in "$@"; do
        case $flag in
            --skip-player) skip_player=true ;;
            --strict) strict=true ;;
            -h|--help) printf '%s\n' 'Usage: bash install-codecs.sh [--skip-player] [--strict]'; return ;;
            *) log_err "Unknown option: $flag"; return 2 ;;
        esac
    done
    exec </dev/null
    with_worker_lifecycle codec_error codecs_host "$skip_player" "$strict" "$@"
}
