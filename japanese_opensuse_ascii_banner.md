# Japanese-Styled Text ASCII Art Banner for openSUSE Tumbleweed

## Neo-Tokyo Shadow (`OPENSUSE`)

Pure ANSI Shadow block typography sized strictly **<= 76 columns wide** (safe on a fresh 80-column TTY), styled with a two-tone **White (`OPEN`) + openSUSE Green (`SUSE`)** terminal split and Japanese cyberpunk HUD accents.

```text
 ██████╗  ██████╗  ███████╗ ███╗   ██╗ ███████╗ ██╗   ██╗ ███████╗ ███████╗
██╔═══██╗ ██╔══██╗ ██╔════╝ ████╗  ██║ ██╔════╝ ██║   ██║ ██╔════╝ ██╔════╝
██║   ██║ ██████╔╝ █████╗   ██╔██╗ ██║ ███████╗ ██║   ██║ ███████╗ █████╗  
██║   ██║ ██╔═══╝  ██╔══╝   ██║╚██╗██║ ╚════██║ ██║   ██║ ╚════██║ ██╔══╝  
╚██████╔╝ ██║      ███████╗ ██║ ╚████║ ███████║ ╚██████╔╝ ███████║ ███████╗
 ╚═════╝  ╚═╝      ╚══════╝ ╚═╝  ╚═══╝ ╚══════╝  ╚═════╝  ╚══════╝ ╚══════╝
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  [ タンブルウィード ]  極限軽量構築  //  GNOME ・ NVIDIA ・ CUDA ・ FISH
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

---

## Drop-In Bash Function (Color-Coded for `install.sh`)

Implements the banner with a **Bold White (`OPEN`) + openSUSE Green (`SUSE`)** split, crimson Japanese bracket tag, cyan component list, and dim divider lines (gracefully degrades to plain text when `NO_COLOR` is set or output is not a TTY):

```bash
print_banner() {
    local rst="" wht="" grn="" red="" cyn="" dim=""
    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        rst='\033[0m'
        wht='\033[1;37m'
        grn='\033[1;32m'
        red='\033[1;31m'
        cyn='\033[1;36m'
        dim='\033[2;37m'
    fi

    printf "\n"
    printf "%b\n" "${wht} ██████╗  ██████╗  ███████╗ ███╗   ██╗ ${grn}███████╗ ██╗   ██╗ ███████╗ ███████╗${rst}"
    printf "%b\n" "${wht}██╔═══██╗ ██╔══██╗ ██╔════╝ ████╗  ██║ ${grn}██╔════╝ ██║   ██║ ██╔════╝ ██╔════╝${rst}"
    printf "%b\n" "${wht}██║   ██║ ██████╔╝ █████╗   ██╔██╗ ██║ ${grn}███████╗ ██║   ██║ ███████╗ █████╗  ${rst}"
    printf "%b\n" "${wht}██║   ██║ ██╔═══╝  ██╔══╝   ██║╚██╗██║ ${grn}╚════██║ ██║   ██║ ╚════██║ ██╔══╝  ${rst}"
    printf "%b\n" "${wht}╚██████╔╝ ██║      ███████╗ ██║ ╚████║ ${grn}███████║ ╚██████╔╝ ███████║ ███████╗${rst}"
    printf "%b\n" "${wht} ╚═════╝  ╚═╝      ╚══════╝ ╚═╝  ╚═══╝ ${grn}╚══════╝  ╚═════╝  ╚══════╝ ╚══════╝${rst}"
    printf "%b\n" "${dim}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${rst}"
    printf "%b\n" "  ${red}[ タンブルウィード ]${rst}  ${wht}極限軽量構築${rst}  ${dim}//${rst}  ${cyn}GNOME ・ NVIDIA ・ CUDA ・ FISH${rst}"
    printf "%b\n" "${dim}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${rst}"
    printf "\n"
}
```