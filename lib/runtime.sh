log() {
    printf '[tw-provision] %s\n' "$*"
}

die() {
    log_err "$*"
    exit 1
}

cleanup_workers() {
    local pid
    for pid in "${!live_workers[@]}"; do
        kill -TERM -- "-$pid" 2>/dev/null || true
    done
    for pid in "${!live_workers[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
}

with_worker_lifecycle() {
    # Bash functions and traps share these locals for the duration of this run.
    local failure_reporter=$1
    shift
    local -a worker_order=()
    local -A live_workers=()
    trap 'cleanup_workers' EXIT
    trap '"$failure_reporter" "$?" "$LINENO" "$BASH_COMMAND"' ERR
    trap 'exit 130' INT
    trap 'exit 143' TERM
    "$@"
}

report_failure() {
    local status=$1 line=$2 command=$3
    printf '[tw-provision] Line %s failed (exit %s): %s\n' "$line" "$status" "$command" >&2
    exit "$status"
}

start_worker() {
    local log_dir=$1 name=$2 output=/dev/null pid
    shift 2
    if [[ -n $log_dir ]]; then
        output=$log_dir/$name.log
    fi
    # Give each worker a process group so cleanup can stop its commands too.
    set -m
    (
        set +m
        trap - EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM
        "$name" "$@"
    ) >"$output" 2>&1 &
    pid=$!
    set +m
    live_workers[$pid]=$name
    worker_order+=("$pid")
    if [[ -n $log_dir ]]; then
        printf '%s\n' "$pid" >"$log_dir/$name.pid"
    fi
}

wait_for_workers() {
    local log_dir=$1 pid name status
    for pid in "${worker_order[@]}"; do
        name=${live_workers[$pid]}
        if wait "$pid"; then
            unset 'live_workers[$pid]'
        else
            status=$?
            unset 'live_workers[$pid]'
            log "$name failed (exit $status). Log: $log_dir/$name.log" >&2
            tail -n 30 "$log_dir/$name.log" >&2
            return "$status"
        fi
    done
    worker_order=()
}

sudo_heartbeat() {
    while sleep 45; do
        sudo -n -v
    done
}

validate_host() {
    local ID=
    if [[ -r /etc/os-release ]]; then
        # shellcheck source=/dev/null
        . /etc/os-release
    fi
    [[ $ID == opensuse-tumbleweed ]] || die 'Run this on openSUSE Tumbleweed.'
    [[ $(uname -m) == x86_64 ]] || die 'This installer requires x86_64.'
}

provision_as_root() {
    local entry=$1 original_user
    shift
    original_user=$(id -un)
    sudo -v
    start_worker '' sudo_heartbeat
    # Serialize the full bundle from memory for both file and piped invocations.
    sudo -E TARGET_USER="$original_user" bash -s -- "$@" < <(
        declare -f "$entry"
        printf '%s "$@"\n' "$entry"
    )
}

resolve_target_user() {
    local target_user=${SUDO_USER:-${TARGET_USER:-}} account target_uid target_home
    if [[ -z $target_user ]]; then
        target_user=$(first_login_user </etc/passwd)
    fi
    [[ -n $target_user ]] || die 'No non-root login user was found.'
    account=$(getent passwd -- "$target_user") || die "User $target_user does not exist."
    IFS=: read -r _ _ target_uid _ _ target_home _ <<<"$account"
    [[ $target_uid != 0 && $target_home == /* && $target_home != / && -d $target_home ]] \
        || die "User $target_user must be non-root and have a home directory."
    printf '%s\n' "$target_user"
}

create_run_log_directory() {
    local log_root=/tmp/tw-provision-logs
    if [[ ! -e $log_root ]]; then
        mkdir -m 0700 -- "$log_root"
    fi
    [[ ! -L $log_root && -d $log_root && -O $log_root ]] \
        || die "Expected a root-owned directory at $log_root."
    chmod 0700 "$log_root"
    mktemp -d "$log_root/run.XXXXXXXX"
}

create_rollback_snapshot() {
    local description=${1:-Pre-Tumbleweed-Provision} root_filesystem
    root_filesystem=$(findmnt -n -o FSTYPE --target /)
    if [[ $root_filesystem == btrfs ]] && command -v snapper >/dev/null; then
        snapper create --description "$description" --userdata important=yes \
            || log 'Snapper could not create the pre-provisioning snapshot.'
    fi
}
