#!/usr/bin/env bash

main() {
    set -Eeuo pipefail

    local reboot=true cuda_mode=minimal flag
    for flag in "$@"; do
        case $flag in
            --no-reboot) reboot=false ;;
            --skip-cuda|--full-cuda)
                if [[ $cuda_mode != minimal && $cuda_mode != "${flag#--}" ]]; then
                    printf 'Use either --skip-cuda or --full-cuda.\n' >&2
                    exit 2
                fi
                cuda_mode=${flag#--}
                ;;
            --help|-h)
                printf '%s\n' 'Usage: bash install.sh [--no-reboot] [--skip-cuda | --full-cuda]'
                return
                ;;
            *) printf 'Unknown option: %s\n' "$flag" >&2; exit 2 ;;
        esac
    done

    # The final call to main is parsed only after the entire function is read.
    # Close the input stream before any command can inherit it.
    exec </dev/null

    local log_dir= log_root=/tmp/tw-provision-logs
    local target_user account target_uid target_home
    local -a worker_order=()
    local -A live_workers=()

    log() {
        printf '[tw-provision] %s\n' "$*"
    }

    die() {
        log "$*" >&2
        exit 1
    }

    cleanup() {
        local pid
        for pid in "${!live_workers[@]}"; do
            kill -TERM -- "-$pid" 2>/dev/null || true
        done
        for pid in "${!live_workers[@]}"; do
            wait "$pid" 2>/dev/null || true
        done
    }

    report_failure() {
        local status=$1 line=$2 command=$3
        printf '[tw-provision] Line %s failed (exit %s): %s\n' "$line" "$status" "$command" >&2
        exit "$status"
    }

    start_worker() {
        local name=$1 output=$2 pid
        # Give each worker a process group so cleanup can stop its commands too.
        set -m
        (
            set +m
            trap - EXIT
            trap 'exit 130' INT
            trap 'exit 143' TERM
            "$name"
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
        local pid name status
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

    replace_config() (
        local path=$1 temporary preserve_metadata=false
        shift
        if [[ ! -L $path && -e $path ]]; then
            [[ -f $path ]] || die "Expected a regular configuration file at $path."
            preserve_metadata=true
        fi
        temporary=$(mktemp -- "$path.XXXXXXXX")
        trap 'rm -f -- "$temporary"' EXIT
        "$@" >"$temporary"
        if [[ $preserve_metadata == true ]]; then
            if cmp -s -- "$temporary" "$path"; then
                return
            fi
            chown --reference="$path" "$temporary"
            chmod --reference="$path" "$temporary"
            if [[ -e /sys/fs/selinux/enforce ]]; then
                chcon --reference="$path" "$temporary"
            fi
        else
            chmod 0644 "$temporary"
        fi
        mv -fT -- "$temporary" "$path"
        if [[ $preserve_metadata == false && -e /sys/fs/selinux/enforce ]]; then
            restorecon "$path"
        fi
    )

    configure_zypp() {
        local source=/etc/zypp/zypp.conf
        if [[ ! -f $source ]]; then
            source=/usr/etc/zypp/zypp.conf
            [[ -f $source ]] || die "Could not locate the libzypp configuration."
        fi
        replace_config /etc/zypp/zypp.conf awk '
            function settings() {
                print "solver.onlyRequires = true"
                print "download.max_concurrent_connections = 8"
                print "multiversion = provides:multiversion(kernel)"
            }
            /^[[:space:]]*\[main\][[:space:]]*$/ {
                print
                if (!seen++) settings()
                in_main = 1
                next
            }
            /^[[:space:]]*\[/ { in_main = 0 }
            in_main && /^[[:space:]]*#?[[:space:]]*(solver\.onlyRequires|download\.max_concurrent_connections|multiversion)[[:space:]]*=/ { next }
            { print }
            END { if (!seen) exit 1 }
        ' "$source"
    }

    zypp() {
        LC_ALL=C ZYPP_PCK_PRELOAD=1 zypper --non-interactive "$@"
    }

    add_cuda_repo() {
        local url=https://developer.download.nvidia.com/compute/cuda/repos/suse16/x86_64/
        local repos repo_url
        repos=$(zypp --no-refresh repos --uri)
        repo_url=$(awk -F '|' '{
            alias = $2
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", alias)
            if (alias == "cuda") {
                uri = $NF
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", uri)
                print uri
            }
        }' <<<"$repos")
        if [[ -z $repo_url ]]; then
            zypp addrepo --check --refresh --no-gpgcheck "$url" cuda
        elif [[ ${repo_url%/} == "${url%/}" ]]; then
            zypp modifyrepo --enable --refresh cuda
        else
            die "The repository alias cuda already points to $repo_url."
        fi
    }

    select_cuda_branch() {
        local results
        if ! results=$(zypp --no-refresh search --details --repo cuda 'cuda-compiler-13-*'); then
            log 'CUDA compiler search failed. Trying branch 13-5.' >&2
            return
        fi
        cuda_branch=$(awk -F '|' '
            {
                name = $2; kind = $3; arch = $5
                gsub(/[[:space:]]/, "", name)
                gsub(/[[:space:]]/, "", kind)
                gsub(/[[:space:]]/, "", arch)
                if (kind != "package" || arch != "x86_64" || name !~ /^cuda-compiler-13-[0-9]+$/) next
                minor = substr(name, length("cuda-compiler-13-") + 1) + 0
                if (!found || minor > latest) latest = minor
                found = 1
            }
            END { if (found) print "13-" latest; else print "13-5" }
        ' <<<"$results")
    }

    async_hostname() {
        hostnamectl set-hostname suse
        replace_config /etc/hosts awk '
            $1 == "127.0.1.1" {
                if (!seen++) print "127.0.1.1 suse"
                next
            }
            { print }
            END { if (!seen) print "127.0.1.1 suse" }
        ' /etc/hosts
    }

    async_polkit_flatpak() {
        mkdir -p /etc/polkit-1/rules.d
        replace_config /etc/polkit-1/rules.d/99-flatpak-wheel.rules cat <<'RULES'
polkit.addRule(function(action, subject) {
    if (action.id.startsWith("org.freedesktop.Flatpak.") &&
        subject.isInGroup("wheel") && subject.active) {
        return polkit.Result.YES;
    }
});
RULES
        mkdir -p /etc/polkit-default-privs
        set_flatpak_overrides /etc/polkit-default-privs/local
        set_flatpak_overrides /etc/polkit-default-privs.local
    }

    set_flatpak_overrides() {
        local overrides=$1 source=/dev/null
        if [[ -f $overrides ]]; then
            source=$overrides
        fi
        replace_config "$overrides" awk '
            $1 ~ /^org\.freedesktop\.Flatpak\.(app-install|app-update|runtime-install|runtime-update|modify-repo)$/ { next }
            { print }
            END {
                print "org.freedesktop.Flatpak.app-install        yes"
                print "org.freedesktop.Flatpak.app-update         yes"
                print "org.freedesktop.Flatpak.runtime-install    yes"
                print "org.freedesktop.Flatpak.runtime-update     yes"
                print "org.freedesktop.Flatpak.modify-repo        yes"
            }
        ' "$source"
    }

    async_env_profiles() {
        mkdir -p /etc/profile.d /etc/fish/conf.d
        replace_config /etc/profile.d/cuda.sh cat <<'SH'
if [ -d /usr/local/cuda/bin ]; then
    case ":${PATH-}:" in
        *:/usr/local/cuda/bin:*) ;;
        *) export PATH="/usr/local/cuda/bin${PATH:+:${PATH}}" ;;
    esac
fi
if [ -d /usr/local/cuda/lib64 ]; then
    case ":${LD_LIBRARY_PATH-}:" in
        *:/usr/local/cuda/lib64:*) ;;
        *) export LD_LIBRARY_PATH="/usr/local/cuda/lib64${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}" ;;
    esac
fi
SH
        replace_config /etc/fish/conf.d/cuda.fish cat <<'FISH'
if test -d /usr/local/cuda/bin
    fish_add_path -g /usr/local/cuda/bin
end
if test -d /usr/local/cuda/lib64; and not contains -- /usr/local/cuda/lib64 $LD_LIBRARY_PATH
    set -gx LD_LIBRARY_PATH /usr/local/cuda/lib64 $LD_LIBRARY_PATH
end
FISH
    }

    as_target_user() {
        sudo -H -u "$target_user" -- env -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
            -u XDG_CACHE_HOME -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS "$@"
    }

    async_user_shell() {
        if ! grep -qxF /usr/bin/fish /etc/shells; then
            printf '%s\n' /usr/bin/fish >>/etc/shells
        fi
        if ! getent group wheel >/dev/null; then
            groupadd -r wheel
        fi
        usermod -aG wheel -s /usr/bin/fish -- "$target_user"
        as_target_user bash -euc '
            umask 077
            config_dir=$HOME/.config/fish
            mkdir -p -- "$config_dir"
            if [[ ! -O $config_dir ]]; then
                printf "%s must be owned by %s.\n" "$config_dir" "$(id -un)" >&2
                exit 1
            fi
            set -o noclobber
            if [[ ! -e $config_dir/config.fish && ! -L $config_dir/config.fish ]]; then
                : >"$config_dir/config.fish"
            fi
        '
    }

    async_flatpak_remote() {
        as_target_user flatpak remote-add --user --if-not-exists flathub \
            https://dl.flathub.org/repo/flathub.flatpakrepo
    }

    async_systemd_services() {
        local polkit_state
        set_polkit_default_privs
        systemctl enable NetworkManager.service gdm.service
        polkit_state=$(systemctl is-enabled polkit.service) || true
        if [[ $polkit_state == static ]]; then
            systemctl add-wants graphical.target polkit.service
        else
            systemctl enable polkit.service
        fi
        systemctl set-default graphical.target
    }

    initramfs_rebuild() {
        local modeset loader
        mkdir -p /etc/dracut.conf.d /etc/modprobe.d
        replace_config /etc/modprobe.d/99-tw-provision-nvidia.conf cat <<'MODPROBE'
options nvidia_drm modeset=1
blacklist nouveau
MODPROBE
        replace_config /etc/dracut.conf.d/99-tw-provision-nvidia.conf cat <<'DRACUT'
force_drivers+=" nvidia nvidia_modeset nvidia_drm "
add_drivers+=" nvidia_uvm "
omit_drivers+=" nouveau "
DRACUT
        loader=$(update-bootloader --show)
        modeset=$(update-bootloader --get-option nvidia-drm.modeset) || true
        if [[ $modeset != 1 && $modeset != nvidia-drm.modeset=1 ]]; then
            update-bootloader --add-option nvidia-drm.modeset=1
        fi
        case $loader in
            grub2-bls|systemd-boot)
                # These entries can use a copy of the initrd on the EFI partition.
                sdbootutil mkinitrd
                sdbootutil update-all-entries
                ;;
            grub2|grub2-efi)
                dracut -f --regenerate-all
                update-bootloader --config
                ;;
            *) die "Unsupported boot loader: $loader." ;;
        esac
    }

    trap 'cleanup' EXIT
    trap 'report_failure "$?" "$LINENO" "$BASH_COMMAND"' ERR
    trap 'exit 130' INT
    trap 'exit 143' TERM

    local ID=
    if [[ -r /etc/os-release ]]; then
        # shellcheck source=/dev/null
        . /etc/os-release
    fi
    [[ $ID == opensuse-tumbleweed ]] || die 'Run this on openSUSE Tumbleweed.'
    [[ $(uname -m) == x86_64 ]] || die 'This installer requires x86_64.'

    if (( EUID != 0 )); then
        target_user=$(id -un)
        sudo -v
        start_worker sudo_heartbeat /dev/null
        # Reuse the parsed function for both file and piped invocations.
        sudo -E TARGET_USER="$target_user" bash -s -- "$@" < <(
            declare -f main
            printf 'main "$@"\n'
        )
        exit 0
    fi

    target_user=${SUDO_USER:-${TARGET_USER:-}}
    if [[ -z $target_user ]]; then
        target_user=$(awk -F : '$3 >= 1000 && $3 != 65534 && $6 != "/" && $7 !~ /\/(nologin|false)$/ { print $1; exit }' /etc/passwd)
    fi
    [[ -n $target_user ]] || die 'No non-root login user was found.'
    account=$(getent passwd -- "$target_user") || die "User $target_user does not exist."
    IFS=: read -r _ _ target_uid _ _ target_home _ <<<"$account"
    [[ $target_uid != 0 && $target_home == /* && $target_home != / && -d $target_home ]] \
        || die "User $target_user must be non-root and have a home directory."
    if rpm -q cuda >/dev/null || rpm -q cuda-drivers >/dev/null; then
        die 'Remove the CUDA driver metapackages before installing the G07 stack.'
    fi

    local lock_fd
    exec {lock_fd}>/run/tw-provision.lock
    flock -n "$lock_fd" || die 'Another Tumbleweed provisioning run is active.'
    if [[ ! -e $log_root ]]; then
        mkdir -m 0700 -- "$log_root"
    fi
    [[ ! -L $log_root && -d $log_root && -O $log_root ]] \
        || die "Expected a root-owned directory at $log_root."
    chmod 0700 "$log_root"
    log_dir=$(mktemp -d "$log_root/run.XXXXXXXX")
    log "Worker logs: $log_dir"

    local root_filesystem
    root_filesystem=$(findmnt -n -o FSTYPE --target /)
    if [[ $root_filesystem == btrfs ]] && command -v snapper >/dev/null; then
        snapper create --description Pre-Tumbleweed-Provision --userdata important=yes \
            || log 'Snapper could not create the pre-provisioning snapshot.'
    fi
    configure_zypp
    if ! rpm -q openSUSE-repos-Tumbleweed-NVIDIA >/dev/null; then
        zypp --gpg-auto-import-keys install --no-recommends --auto-agree-with-licenses \
            openSUSE-repos-Tumbleweed-NVIDIA
    fi
    if [[ $cuda_mode != skip-cuda ]]; then
        add_cuda_repo
    fi

    local cuda_branch=13-5 cuda_status=skipped driver_version
    local -a packages=(
        gnome-shell gnome-session gdm gnome-control-center gnome-console nautilus
        NetworkManager pipewire pipewire-pulseaudio wireplumber
        xdg-desktop-portal-gnome adwaita-icon-theme gvfs
        chromium gnome-text-editor gnome-calculator gnome-screenshot gnome-tweaks
        loupe file-roller flatpak gnome-software polkit polkit-default-privs
        fish gcc-c++
        nvidia-open-driver-G07-signed-kmp-meta nvidia-userspace-meta-G07
        nvidia-compute-G07 nvidia-compute-utils-G07 libnvidia-egl-gbm1 libnvidia-egl-wayland1
    )
    local -a install_options=(--no-recommends --auto-agree-with-licenses)

    log 'Refreshing repositories and preloading packages.'
    start_worker async_hostname "$log_dir/async_hostname.log"
    start_worker async_polkit_flatpak "$log_dir/async_polkit_flatpak.log"
    start_worker async_env_profiles "$log_dir/async_env_profiles.log"
    zypp --gpg-auto-import-keys refresh
    if [[ $cuda_mode != skip-cuda ]]; then
        select_cuda_branch
        if [[ $cuda_mode == full-cuda ]]; then
            packages+=("cuda-toolkit-$cuda_branch")
        else
            packages+=("cuda-compiler-$cuda_branch" "cuda-cudart-devel-$cuda_branch"
                       "cuda-libraries-devel-$cuda_branch")
        fi
    fi
    local preload_log=$log_dir/package-preload.xml
    log "Package preload log: $preload_log"
    zypp --xmlout --no-refresh install "${install_options[@]}" --download-only "${packages[@]}" >"$preload_log"
    # The download pass uses the same cached metadata and solver options as the install.
    grep -q '^<install-summary[ >]' "$preload_log" || die "Missing Zypper transaction summary. See $preload_log."
    if grep -Eq '^[[:space:]]*<solvable type="package" name="(cuda|cuda-drivers(-[^"]+)?|cuda-13-[0-9]+)"' "$preload_log"; then
        die "Zypper selected a CUDA metapackage that could replace the G07 stack. See $preload_log."
    fi
    wait_for_workers
    log 'Installing the preloaded packages.'
    zypp --no-refresh install "${install_options[@]}" "${packages[@]}"

    if [[ $cuda_mode != skip-cuda ]]; then
        local nvcc=/usr/local/cuda/bin/nvcc nvcc_version
        local cuda_release=${cuda_branch/-/.}
        if [[ ! -x $nvcc ]] || ! nvcc_version=$("$nvcc" --version) ||
            [[ $nvcc_version != *"release $cuda_release,"* ]]; then
            update-alternatives --set cuda "/usr/local/cuda-$cuda_release"
            nvcc_version=$("$nvcc" --version)
        fi
        [[ $nvcc_version == *"release $cuda_release,"* ]] \
            || die "Expected CUDA $cuda_branch at $nvcc. Check the cuda alternatives selection."
        cuda_status="$cuda_release ($cuda_mode)"
    fi
    driver_version=$(rpm -q --queryformat '%{VERSION}' nvidia-userspace-meta-G07)

    log "Finalizing the desktop for $target_user and rebuilding the initramfs."
    start_worker async_user_shell "$log_dir/async_user_shell.log"
    start_worker async_flatpak_remote "$log_dir/async_flatpak_remote.log"
    start_worker async_systemd_services "$log_dir/async_systemd_services.log"
    start_worker initramfs_rebuild "$log_dir/initramfs_rebuild.log"
    wait_for_workers

    printf 'Provisioning complete.\n  Hostname: suse\n  User: %s (/usr/bin/fish)\n  NVIDIA: G07 open driver %s\n  CUDA: %s\n' \
        "$target_user" "$driver_version" "$cuda_status"
    if [[ $reboot == true ]]; then
        systemctl reboot
    else
        log 'Reboot skipped by request.'
    fi
}

main "$@"
