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
    replace_config /etc/zypp/zypp.conf render_zypp_config <"$source"
}

set_flatpak_overrides() {
    local overrides=$1 source=/dev/null
    if [[ -f $overrides ]]; then
        source=$overrides
    fi
    replace_config "$overrides" render_flatpak_overrides <"$source"
}

render_zypp_config() {
    awk '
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
    '
}

render_hosts() {
    local hostname=$1
    awk -v hostname="$hostname" '
        $1 == "127.0.1.1" {
            if (!seen++) print "127.0.1.1", hostname
            next
        }
        { print }
        END { if (!seen) print "127.0.1.1", hostname }
    '
}

render_flatpak_overrides() {
    awk '
        $1 ~ /^org\.freedesktop\.Flatpak\.(app-install|app-update|runtime-install|runtime-update|modify-repo)$/ { next }
        { print }
        END {
            print "org.freedesktop.Flatpak.app-install        yes"
            print "org.freedesktop.Flatpak.app-update         yes"
            print "org.freedesktop.Flatpak.runtime-install    yes"
            print "org.freedesktop.Flatpak.runtime-update     yes"
            print "org.freedesktop.Flatpak.modify-repo        yes"
        }
    '
}
