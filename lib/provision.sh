provision() {
    set -Eeuo pipefail

    local options reboot cuda_mode skip_player strict
    if ! options=$(parse_install_options "$@"); then
        printf '%s\n' "$options" >&2
        exit 2
    fi
    if [[ $options == help ]]; then
        printf '%s\n' 'Usage: bash install.sh [--no-reboot] [--skip-cuda | --full-cuda] [--skip-player] [--strict]'
        return
    fi
    IFS=' ' read -r reboot cuda_mode skip_player strict <<<"$options"

    # main has already been parsed in full. Child processes need no script input.
    exec </dev/null
    with_worker_lifecycle report_failure provision_host "$reboot" "$cuda_mode" "$skip_player" "$strict" "$@"
}

provision_host() {
    local reboot=$1 cuda_mode=$2 skip_player=$3 strict=$4
    shift 4

    validate_host
    if (( EUID != 0 )); then
        provision_as_root main "$@"
        exit 0
    fi

    print_banner

    local target_user log_dir lock_fd
    target_user=$(resolve_target_user)
    check_driver_conflicts
    exec {lock_fd}>/run/tw-provision.lock
    flock -n "$lock_fd" || die 'Another Tumbleweed provisioning run is active.'
    log_dir=$(create_run_log_directory)
    log "Worker logs: $log_dir"

    create_rollback_snapshot
    prepare_repositories "$cuda_mode"

    log 'Refreshing repositories and preloading packages.'
    start_worker "$log_dir" async_hostname
    start_worker "$log_dir" async_polkit_flatpak
    start_worker "$log_dir" async_env_profiles
    refresh_repositories

    local cuda_branch= manifest
    if [[ $cuda_mode != skip-cuda ]]; then
        cuda_branch=$(select_cuda_branch)
    fi
    manifest=$(package_manifest "$cuda_mode" "$cuda_branch")
    local -a packages=()
    mapfile -t packages <<<"$manifest"
    preload_packages "$log_dir/package-preload.xml" "${packages[@]}"
    wait_for_workers "$log_dir"
    install_preloaded_packages "${packages[@]}"

    local cuda_status=skipped driver_version
    if [[ $cuda_mode != skip-cuda ]]; then
        local cuda_release=${cuda_branch/-/.}
        verify_cuda_compiler "$cuda_release"
        cuda_status="$cuda_release ($cuda_mode)"
    fi
    driver_version=$(installed_driver_version)

    provision_codecs "$target_user" "$skip_player" "$strict"

    log "Finalizing the desktop for $target_user and rebuilding the initramfs."
    start_worker "$log_dir" async_user_shell "$target_user"
    start_worker "$log_dir" async_flatpak_remote "$target_user"
    start_worker "$log_dir" async_systemd_services
    start_worker "$log_dir" initramfs_rebuild
    wait_for_workers "$log_dir"

    printf 'Provisioning complete.\n  Hostname: suse\n  User: %s (/usr/bin/fish)\n  NVIDIA: G07 open driver %s\n  CUDA: %s\n' \
        "$target_user" "$driver_version" "$cuda_status"
    if [[ $reboot == true ]]; then
        systemctl reboot
    else
        log 'Reboot skipped by request.'
    fi
}
