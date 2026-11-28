# Read the enabled repository list produced by zypper repos --alias --uri.
official_media_repos() {
    awk -F '|' '{
        for (i = 1; i <= NF; i++) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i)
            if ($i ~ /\/tumbleweed\/repo\/oss\/?$/ ||
                $i ~ /^https?:\/\/codecs\.opensuse\.org\/openh264\/openSUSE_Tumbleweed\/?$/) {
                print $2
                break
            }
        }
    }'
}

# Select the SONAMEs required by the installed consumers, including parallel FFmpeg ABIs.
ffmpeg_libraries() {
    sed -nE 's/^libavcodec\.so\.([0-9]+)\(.*\)\(64bit\)$/libavcodec\1/p' | sort -u
}

check_codec_transaction() {
    local allowed=" $* "
    awk -v allowed="$allowed" '
        # FFmpeg pins its runtime libraries to the same package build.
        function codec_vendor(name, row) {
            return index(row, " repository=\"packman-essentials\"") &&
                (index(allowed, " " name " ") ||
                 name ~ /^lib(avutil|avformat|avfilter|avdevice|swscale|swresample|postproc)[0-9]+(_[0-9]+)?$/)
        }
        /^<install-summary[ >]/ { summary = 1 }
        /^<\/install-summary>/ { complete = 1 }
        /^<to-/ { section = $0 }
        /^<\/to-/ { section = "" }
        /^<solvable / {
            name = $0
            sub(/^.* type="[^"]+" name="/, "", name)
            sub(/".*$/, "", name)
            if ((name ~ /^(Mesa|pipewire|libpipewire|gnome|libgnome|wireplumber)(-|[0-9]|$)/ &&
                 index($0, " repository=\"packman-essentials\"")) ||
                section == "<to-remove>" || section == "<to-change-arch>" ||
                (section == "<to-change-vendor>" && !codec_vendor(name, $0))) {
                print "Unsafe codec transaction: " section " " name > "/dev/stderr"
                refused = 1
            }
        }
        END { exit !(summary && complete && !refused) }
    '
}

codec_solver_skew() {
    case $1 in
        104) return 0 ;; # A requested package is missing in this snapshot.
        4) grep -Eiq '<problem[ >]|nothing provides|requires .*cannot be provided|cannot be installed|conflicts with' <<<"$2" ;;
        *) return 1 ;;
    esac
}
