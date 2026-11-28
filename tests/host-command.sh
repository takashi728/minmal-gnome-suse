#!/usr/bin/env bash
set -eu

command_name=${0##*/}
state=/tmp/test-state
printf '%s %s\n' "$command_name" "$*" >> "$state/calls"

case $command_name in
    findmnt) printf 'btrfs\n' ;;
    dracut) if [[ $MOCK_FAILURE == dracut ]]; then exit 23; fi ;;
    hostnamectl) printf '%s\n' "${2:-}" > "$state/hostname" ;;
    rpm)
        if [[ $* == '-q openSUSE-repos-Tumbleweed-NVIDIA' ]]; then
            test -e "$state/nvidia-repo"
        elif [[ $* == *'%{VERSION}'* ]]; then
            printf '595.99.02\n'
        else
            exit 1
        fi
        ;;
    sudo)
        case $1 in
            -v|-n) exit 0 ;;
            -H)
                shift 4
                HOME=/home/alice exec "$@"
                ;;
            -E) cat > "$state/elevated-script" ;;
            *) exit 2 ;;
        esac
        ;;
    systemctl)
        if [[ $* == 'is-enabled polkit.service' ]]; then
            printf 'static\n'
        fi
        ;;
    update-bootloader)
        case $1 in
            --show) printf '%s\n' "${MOCK_BOOTLOADER:-grub2-efi}" ;;
            --get-option) if [[ -f $state/modeset ]]; then cat "$state/modeset"; fi ;;
            --add-option) printf '%s\n' "$2" > "$state/modeset" ;;
        esac
        ;;
    zypper)
        [[ ${ZYPP_PCK_PRELOAD:-} == 1 ]]
        if IFS= read -r unexpected; then exit 91; fi
        case " $* " in
            *' openSUSE-repos-Tumbleweed-NVIDIA '*) touch "$state/nvidia-repo" ;;
            *' search '*)
                printf '%s\n' '  | cuda-compiler-13-12 | package | 13.12 | x86_64 | cuda' \
                    '  | cuda-compiler-13-5 | package | 13.5 | x86_64 | cuda' \
                    '  | cuda-compiler-13-99 | package | 13.99 | aarch64 | cuda'
                ;;
            *' --download-only '*)
                printf '<install-summary>\n<to-install>\n'
                if [[ $MOCK_FAILURE == cuda-in-plan ]]; then
                    printf '<solvable type="package" name="cuda-drivers"/>\n'
                fi
                printf '</to-install>\n</install-summary>\n'
                ;;
            *' install '*' cuda-toolkit-13-12 '*)
                mkdir -p /usr/local/cuda/bin
                cat >/usr/local/cuda/bin/nvcc <<'NVCC'
#!/usr/bin/env bash
printf 'Cuda compilation tools, release 13.12, V13.12.0\n'
NVCC
                chmod +x /usr/local/cuda/bin/nvcc
                ;;
        esac
        ;;
esac
