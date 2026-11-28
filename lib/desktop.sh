async_hostname() {
    hostnamectl set-hostname suse
    replace_config /etc/hosts render_hosts suse </etc/hosts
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
    local target_user=$1
    shift
    sudo -H -u "$target_user" -- env -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
        -u XDG_CACHE_HOME -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS "$@"
}

async_user_shell() {
    local target_user=$1
    if ! grep -qxF /usr/bin/fish /etc/shells; then
        printf '%s\n' /usr/bin/fish >>/etc/shells
    fi
    if ! getent group wheel >/dev/null; then
        groupadd -r wheel
    fi
    usermod -aG wheel -s /usr/bin/fish -- "$target_user"
    as_target_user "$target_user" bash -euc '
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
    local target_user=$1
    as_target_user "$target_user" flatpak remote-add --user --if-not-exists flathub \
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
