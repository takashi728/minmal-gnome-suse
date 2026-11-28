codec_log() {
    local color=$1 tag=$2
    shift 2
    if [[ ${codec_color:-false} == true ]]; then
        printf '\033[%sm[%s] %s\033[0m\n' "$color" "$tag" "$*"
    else
        printf '[%s] %s\n' "$tag" "$*"
    fi
}
log_step() { codec_log '1;36' STEP "$@"; }
log_info() { codec_log '0;34' INFO "$@"; }
log_ok()   { codec_log '1;32' ' OK ' "$@"; }
log_warn() { codec_log '1;33' WARN "$@"; }
log_err()  { codec_log '1;31' FAIL "$@" >&2; }

codec_error() {
    log_err "Line $2 failed (exit $1): $3"
    exit "$1"
}

configure_packman_essentials() {
    local url=https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/Essentials/
    local repos current
    repos=$(zypp --no-refresh repos --alias --uri)
    current=$(repository_url packman-essentials <<<"$repos")
    if [[ -z $current ]]; then
        zypp --gpg-auto-import-keys addrepo --check --refresh --gpgcheck --priority 90 "$url" packman-essentials
    elif [[ ${current%/} == "${url%/}" ]]; then
        log_info 'Found packman-essentials. Checking priority and signature settings.'
        zypp modifyrepo --enable --refresh --gpgcheck --priority 90 packman-essentials
    else
        log_err "Repository packman-essentials points to an unexpected URL: $current"
        return 1
    fi
    zypp --gpg-auto-import-keys refresh packman-essentials
}

install_official_media() {
    local skip_player=$1 repos aliases alias
    local -a selection=() packages=(gstreamer-plugins-libav gstreamer-plugins-bad gstreamer-plugin-openh264)
    repos=$(zypp --no-refresh repos --show-enabled-only --alias --uri)
    aliases=$(official_media_repos <<<"$repos")
    if [[ -z $aliases ]]; then
        log_err 'No enabled Tumbleweed multimedia source found. Check the OSS and OpenH264 repositories.'
        return 1
    fi
    while IFS= read -r alias; do selection+=(--repo "$alias"); done <<<"$aliases"
    if [[ $skip_player == false ]]; then packages+=(mpv); fi
    zypp --gpg-auto-import-keys install --capability --no-recommends --no-allow-vendor-change \
        "${selection[@]}" "${packages[@]}"
}

packman_codec_targets() {
    local requires libraries inventory consumer
    local -a consumers=(gstreamer-plugins-libav)
    for consumer in chromium mpv libmpv2; do
        if rpm -q "$consumer" >/dev/null; then consumers+=("$consumer"); fi
    done
    requires=$(rpm -q --requires "${consumers[@]}") || return
    libraries=$(ffmpeg_libraries <<<"$requires")
    if [[ -z $libraries ]]; then
        log_err 'Could not identify the FFmpeg ABI required by the installed media packages.'
        return 1
    fi
    printf '%s\n' "$libraries" gstreamer-plugins-bad-codecs gstreamer-plugins-ugly-codecs
    # Some snapshots ship separate Chromium/FFmpeg RPMs. --from selects actual names.
    inventory=$(zypp --no-refresh search --details --type package --repo packman-essentials) || return
    awk -F '|' '{
        name=$2; arch=$5; gsub(/[[:space:]]/, "", name); gsub(/[[:space:]]/, "", arch)
        if (arch == "x86_64" && name ~ /^(chromium-ffmpeg-extra|libavcodec-full|gstreamer-plugins-libav)$/ && !seen[name]++) print name
    }' <<<"$inventory"
}

codec_install_failure() {
    local status=$1 output=$2 strict=$3
    printf '%s\n' "$output" >&2
    if [[ $strict == false ]] && codec_solver_skew "$status" "$output"; then
        return 104
    fi
    log_err "Packman codec installation failed (Zypper exit $status)."
    return "$status"
}

install_packman_codecs() {
    local strict=$1 output
    shift
    local -a options=(--no-recommends --allow-vendor-change --from packman-essentials)
    if output=$(zypp --xmlout --no-refresh install --dry-run "${options[@]}" "$@" 2>&1); then
        check_codec_transaction "$@" <<<"$output" || {
            log_err 'Refusing the proposed Packman transaction. Check the solver plan before retrying.'
            return 1
        }
    else
        codec_install_failure "$?" "$output" "$strict"
        return
    fi
    if output=$(zypp --no-refresh install "${options[@]}" "$@" 2>&1); then
        printf '%s\n' "$output"
    else
        codec_install_failure "$?" "$output" "$strict"
    fi
}

write_media_defaults() {
    as_target_user "$1" bash -euc '
        umask 077
        set -o noclobber
        config=$HOME/.config
        mkdir -p -- "$config"
        if [[ ! -e $config/chromium-flags.conf && ! -L $config/chromium-flags.conf ]]; then
            printf "%s\n" --ozone-platform-hint=auto --enable-features=WaylandWindowDecorations >"$config/chromium-flags.conf"
        fi
        if [[ $1 == false ]]; then
            mkdir -p -- "$config/mpv"
            if [[ ! -e $config/mpv/mpv.conf && ! -L $config/mpv/mpv.conf ]]; then
                printf "%s\n" hwdec=auto-safe vo=gpu-next profile=fast >"$config/mpv/mpv.conf"
            fi
        fi
    ' bash "$2"
}

codec_summary() {
    local target_user=$1 skip_player=$2 deferred=$3 package vendor
    shift 3
    log_step '----- Native media codec summary -----'
    for package in "$@"; do
        if vendor=$(rpm -q --qf '%{VENDOR}' "$package.x86_64") && [[ ${vendor,,} == *packman* ]]; then
            log_ok "$package ($vendor)"
        elif [[ $deferred == true ]]; then
            log_warn "$package has no active Packman RPM."
        else
            log_err "Expected an installed Packman RPM for $package."
            return 1
        fi
    done
    for package in gstreamer-plugin-openh264 gstreamer-plugins-libav; do
        rpm -q --whatprovides "$package"
        log_ok "$package"
    done
    if [[ $skip_player == false ]]; then
        rpm -q mpv
        log_ok mpv
    fi
    if command -v gst-inspect-1.0 >/dev/null; then
        # Plugin inspection loads shared libraries. Run it with the user's privileges.
        as_target_user "$target_user" gst-inspect-1.0 libav >/dev/null
        as_target_user "$target_user" gst-inspect-1.0 openh264 >/dev/null
        log_ok 'GStreamer loaded libav and OpenH264.'
    fi
    log_warn 'If sudo zypper dup reports a codec conflict, keep the installed vendor and retry in 24–48 hours while Packman mirrors sync.'
    log_step '--------------------------------------'
}

provision_codecs() (
    set -Eeuo pipefail
    trap 'codec_error "$?" "$LINENO" "$BASH_COMMAND"' ERR
    local target_user=$1 skip_player=$2 strict=$3 targets status deferred=false codec_color=false
    if [[ -z ${NO_COLOR+x} && -t 1 ]]; then codec_color=true; fi
    local -a packages
    log_step 'Creating the pre-codecs checkpoint.'
    create_rollback_snapshot Pre-Codecs-Provision
    log_step 'Configuring Packman Essentials at priority 90.'
    configure_packman_essentials
    log_step 'Installing official GStreamer, OpenH264 and selected player packages.'
    install_official_media "$skip_player"
    targets=$(packman_codec_targets)
    mapfile -t packages <<<"$targets"
    log_step "Checking Packman transaction for ${packages[*]}."
    if install_packman_codecs "$strict" "${packages[@]}"; then
        log_info 'Packman transaction complete. Verifying installed RPM vendors.'
    else
        status=$?
        if [[ $status != 104 || $strict == true ]]; then
            log_err "Packman codecs could not be installed (exit $status)."
            return "$status"
        fi
        deferred=true
        log_warn 'Packman codecs deferred. A required package or matching FFmpeg ABI is unavailable in this snapshot.'
    fi
    write_media_defaults "$target_user" "$skip_player"
    codec_summary "$target_user" "$skip_player" "$deferred" "${packages[@]}"
)
