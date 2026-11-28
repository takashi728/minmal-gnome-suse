# Render the same artwork for a given mode, independent of the caller's terminal.
render_banner() {
    local white='' green='' red='' cyan='' dim='' reset=''
    if [[ $1 == color ]]; then
        white=$'\033[1;37m'
        green=$'\033[1;32m'
        red=$'\033[1;31m'
        cyan=$'\033[1;36m'
        dim=$'\033[2;37m'
        reset=$'\033[0m'
    fi
    local divider="${dim}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${reset}"

    printf '%s\n' '' \
        "${white} ██████╗  ██████╗  ███████╗ ███╗   ██╗ ${green}███████╗ ██╗   ██╗ ███████╗ ███████╗${reset}" \
        "${white}██╔═══██╗ ██╔══██╗ ██╔════╝ ████╗  ██║ ${green}██╔════╝ ██║   ██║ ██╔════╝ ██╔════╝${reset}" \
        "${white}██║   ██║ ██████╔╝ █████╗   ██╔██╗ ██║ ${green}███████╗ ██║   ██║ ███████╗ █████╗  ${reset}" \
        "${white}██║   ██║ ██╔═══╝  ██╔══╝   ██║╚██╗██║ ${green}╚════██║ ██║   ██║ ╚════██║ ██╔══╝  ${reset}" \
        "${white}╚██████╔╝ ██║      ███████╗ ██║ ╚████║ ${green}███████║ ╚██████╔╝ ███████║ ███████╗${reset}" \
        "${white} ╚═════╝  ╚═╝      ╚══════╝ ╚═╝  ╚═══╝ ${green}╚══════╝  ╚═════╝  ╚══════╝ ╚══════╝${reset}" \
        "$divider" \
        "  ${red}[ タンブルウィード ]${reset}  ${white}極限軽量構築${reset}  ${dim}//${reset}  ${cyan}GNOME ・ NVIDIA ・ CUDA ・ FISH${reset}" \
        "$divider" \
        ''
}

print_banner() {
    local mode=plain
    if [[ -t 1 && ! -v NO_COLOR ]]; then
        mode=color
    fi
    render_banner "$mode"
}
