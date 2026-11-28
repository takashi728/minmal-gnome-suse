parse_install_options() {
    local reboot=true cuda_mode=minimal flag
    for flag in "$@"; do
        case $flag in
            --no-reboot) reboot=false ;;
            --skip-cuda|--full-cuda)
                if [[ $cuda_mode != minimal && $cuda_mode != "${flag#--}" ]]; then
                    printf '%s\n' 'Use either --skip-cuda or --full-cuda.'
                    return 2
                fi
                cuda_mode=${flag#--}
                ;;
            --help|-h) printf '%s\n' help; return ;;
            *) printf 'Unknown option: %s\n' "$flag"; return 2 ;;
        esac
    done
    printf '%s %s\n' "$reboot" "$cuda_mode"
}

first_login_user() {
    awk -F : '$3 >= 1000 && $3 != 65534 && $6 != "/" && $7 !~ /\/(nologin|false)$/ { print $1; exit }'
}

cuda_repo_url() {
    awk -F '|' '{
        alias = $2
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", alias)
        if (alias == "cuda") {
            uri = $NF
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", uri)
            print uri
        }
    }'
}

latest_cuda_branch() {
    local fallback=$1
    awk -F '|' -v fallback="$fallback" '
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
        END { if (found) print "13-" latest; else print fallback }
    '
}

package_manifest() {
    local cuda_mode=$1 cuda_branch=$2
    printf '%s\n' \
        gnome-shell gnome-session gdm gnome-control-center gnome-console nautilus \
        NetworkManager pipewire pipewire-pulseaudio wireplumber \
        xdg-desktop-portal-gnome adwaita-icon-theme gvfs \
        chromium gnome-text-editor gnome-calculator gnome-screenshot gnome-tweaks \
        loupe file-roller flatpak gnome-software polkit polkit-default-privs \
        fish gcc-c++ \
        nvidia-open-driver-G07-signed-kmp-meta nvidia-userspace-meta-G07 \
        nvidia-compute-G07 nvidia-compute-utils-G07 libnvidia-egl-gbm1 libnvidia-egl-wayland1

    case $cuda_mode in
        skip-cuda) ;;
        full-cuda) printf 'cuda-toolkit-%s\n' "$cuda_branch" ;;
        minimal)
            printf '%s\n' "cuda-compiler-$cuda_branch" "cuda-cudart-devel-$cuda_branch" \
                "cuda-libraries-devel-$cuda_branch"
            ;;
    esac
}
