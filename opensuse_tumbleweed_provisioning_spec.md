# Specification: Automated Minimal openSUSE Tumbleweed + GNOME + NVIDIA Provisioning Script

## 1. Overview & Goal
Build a production-grade, idempotent Bash provisioning script (`install.sh`) designed to run on a fresh **openSUSE Tumbleweed** installation (installed using the **Server** or **Minimal** system role at a TTY prompt).

The user must be able to execute the script via a single `curl` command:
```bash
curl -fsSL <RAW_SCRIPT_URL> | bash
```
Upon completion, the script will trigger **one single reboot**, booting the machine directly into a bloat-free **GNOME Wayland** desktop powered by the **NVIDIA G07 Open Kernel Module stack**, with **CUDA (`nvcc`)**, essential daily utilities, **passwordless Flatpak**, hostname set to **`suse`**, and **`fish`** configured as the default user shell.

---

## 2. Execution Contract & `curl | bash` Safety

1. **Stream-Safe Entrypoint:**
   - Wrap the entire script inside a `main()` function and invoke `main "$@"` on the final line so `bash` reads the entire script into memory before executing any command that might read from `stdin` (such as `zypper`, `chsh`, or `flatpak`).
2. **Privilege & Target User Resolution:**
   - If invoked as a non-root user (`$EUID -ne 0`), validate `sudo` access upfront (`sudo -v`), keep the `sudo` timestamp alive via a background heartbeat loop until exit, and re-exec the script under `sudo -E bash` while preserving the original non-root username in `TARGET_USER`.
   - If invoked directly via `curl ... | sudo bash`, resolve `TARGET_USER="${SUDO_USER:-}"`. If `SUDO_USER` is empty, detect the first human user with `UID >= 1000` from `/etc/passwd`. Abort with a clear error if no non-root user exists.
3. **Supported CLI Flags (Optional Overrides):**
   - `--no-reboot`: Skip the automatic reboot at the end (useful for debugging or inspection).
   - `--skip-cuda`: Skip installing the CUDA toolkit and `nvcc` compiler.
   - `--full-cuda`: Install the full `cuda-toolkit-*` package instead of the minimal `cuda-compiler-*` + `cuda-libraries-devel-*` subset.
4. **Strict Error Handling:**
   - Use `set -Eeuo pipefail` with an `ERR` trap that logs the failing line number, command, and exit code, and cleanly terminates any active background worker PIDs.

---

## 3. Asynchronous & Parallel Architecture ("Async It")

To minimize total wall-clock provisioning time from a fresh TTY install to reboot, the script **must** parallelize both network I/O and independent system configuration tasks while strictly respecting `zypper`'s exclusive lock (`/var/run/zypp.pid`).

### 3.1 Parallel Package Downloading (`libzypp`)
- Configure `/etc/zypp/zypp.conf` before package operations:
  - Set `solver.onlyRequires = true` (permanent `--no-recommends` behavior).
  - Set `download.max_concurrent_connections = 8`.
- Explicitly export `ZYPP_PCK_PRELOAD=1` on every `zypper` invocation (note: `sudo` strips `/etc/profile.d/`, so `ZYPP_PCK_PRELOAD=1` must be passed directly into the `zypper` environment).

### 3.2 Pipelined & Concurrent Worker Execution
- **Never** run two `zypper` processes simultaneously (this causes `/var/run/zypp.pid` lock contention).
- **Do** execute independent, non-`zypper` configuration tasks asynchronously in parallel background subshells (`&`), storing each job's PID and log file in `/tmp/tw-provision-logs/`, and synchronizing at explicit `wait` barriers that propagate any non-zero exit code:
  1. **Async Stage 1 (During Repo Refresh & Package Preload):**
     - **Foreground:** `ZYPP_PCK_PRELOAD=1 zypper --non-interactive --gpg-auto-import-keys refresh` followed by `ZYPP_PCK_PRELOAD=1 zypper --non-interactive install --no-recommends --download-only ...` to prefetch all RPMs in parallel.
     - **Background Worker A (`async_hostname`):** Configure hostname to `suse` and update `/etc/hosts`.
     - **Background Worker B (`async_polkit_flatpak`):** Write Polkit rules and `polkit-default-privs.local` overrides for passwordless Flatpak.
     - **Background Worker C (`async_env_profiles`):** Write `/etc/profile.d/cuda.sh` and `/etc/fish/conf.d/cuda.fish` environment definitions.
  2. **Sync Barrier 1:** `wait` for Workers A, B, and C, then run the single batched `zypper install --no-recommends` transaction (which installs immediately from the preloaded local cache).
  3. **Async Stage 2 (Post-Install Finalization):**
     - **Background Worker D (`async_user_shell`):** Add `$TARGET_USER` to `wheel`, change default shell to `/usr/bin/fish`, and initialize `~/.config/fish/config.fish`.
     - **Background Worker E (`async_flatpak_remote`):** Configure user-level Flathub remote (`flatpak remote-add --user --if-not-exists flathub ...`) as `$TARGET_USER` via `sudo -u "$TARGET_USER"`.
     - **Background Worker F (`async_systemd_services`):** Enable `NetworkManager`, `gdm`, `polkit`, and set `systemctl set-default graphical.target`.
     - **Foreground / Heavy I/O Worker G (`initramfs_rebuild`):** Run `dracut -f` to embed the NVIDIA G07 open kernel module and `nvidia-drm` settings into the initramfs.
  4. **Sync Barrier 2:** `wait` for Workers D, E, F, and G to succeed before triggering the final reboot.

---

## 4. Detailed Component Specifications

### 4.1 Safety Snapshot & Base `zypp` Configuration
1. **Snapper Pre-Flight Snapshot:**
   - If `snapper` is available and Btrfs root is active, create a rollback checkpoint before modifying the system:
     ```bash
     snapper create --description "Pre-Tumbleweed-Provision" --userdata "important=yes" || true
     ```
2. **`/etc/zypp/zypp.conf` Modifications:**
   - Uncomment/set `solver.onlyRequires = true`.
   - Uncomment/set `download.max_concurrent_connections = 8`.
   - Verify `multiversion = provides:multiversion(kernel)` remains enabled so kernel updates do not break NVIDIA KMPs.

### 4.2 Repositories
1. **NVIDIA Driver Repository:**
   - Install `openSUSE-repos-Tumbleweed-NVIDIA` with `--no-recommends`.
2. **NVIDIA CUDA Repository (unless `--skip-cuda` is passed):**
   - Add the official SUSE 16 / Tumbleweed CUDA repo idempotently:
     ```bash
     zypper addrepo --check --refresh --no-gpgcheck https://developer.download.nvidia.com/compute/cuda/repos/suse16/x86_64/ cuda || true
     ```
   - Refresh all repos with `--gpg-auto-import-keys`.

### 4.3 Package Manifest (All installed with `--no-recommends`)

1. **Minimal GNOME Wayland Desktop:**
   - `gnome-shell`
   - `gdm`
   - `gnome-control-center`
   - `gnome-console`
   - `nautilus`
   - `NetworkManager`
   - `pipewire`
   - `wireplumber`
   - `xdg-desktop-portal-gnome`
   - `adwaita-icon-theme`
   - `gvfs`
2. **Essential Daily Utilities (`archinstall`-equivalent usability):**
   - `chromium`
   - `gnome-text-editor`
   - `gnome-calculator`
   - `gnome-screenshot`
   - `gnome-tweaks`
   - `loupe`
   - `file-roller`
   - `flatpak`
3. **Shell & Developer Base:**
   - `fish`
   - `gcc-c++` (required host compiler for `nvcc`)
4. **NVIDIA G07 Open Kernel & Userspace Stack:**
   - `nvidia-open-driver-G07-signed-kmp-meta`
   - `nvidia-userspace-meta-G07`
   - `nvidia-compute-G07`
   - `nvidia-compute-utils-G07`
   - *(Note: Ensure `nvidia-drm.modeset=1` is present in kernel boot parameters if not already set by the G07 RPMs).*
5. **CUDA Toolkit & `nvcc` Compiler (unless `--skip-cuda` is passed):**
   - Dynamically query `zypper se -s 'cuda-compiler-13-*'` to select the latest `13-x` branch available in the repo (fallback to `13-5` if parsing fails).
   - **Default (Minimal Compiler + Headers, no Nsight GUI/docs bloat):**
     - `cuda-compiler-<VER>`
     - `cuda-cudart-devel-<VER>`
     - `cuda-libraries-devel-<VER>`
   - **If `--full-cuda` is passed:**
     - `cuda-toolkit-<VER>`
   - **CRITICAL CONSTRAINT:** Never install `cuda` or `cuda-drivers` meta-packages, as they conflict with `nvidia-open-driver-G07-signed-kmp-meta`.

### 4.4 Hostname Configuration (`localhost` -> `suse`)
- Set the static, transient, and pretty hostname to `suse`:
  ```bash
  hostnamectl set-hostname suse
  ```
- Ensure `/etc/hosts` maps `127.0.1.1` to `suse` (replacing any stale `localhost` alias on `127.0.1.1` while preserving `127.0.0.1 localhost`) so `sudo` and X11/Wayland local socket resolution never stall.

### 4.5 Default User Shell (`bash` -> `fish`) & CUDA Path Integration
1. **Change Default Shell:**
   - Verify `/usr/bin/fish` is listed in `/etc/shells` (append if missing).
   - Set `$TARGET_USER`'s login shell to `/usr/bin/fish`:
     ```bash
     usermod -s /usr/bin/fish "$TARGET_USER"
     ```
2. **Configure Global & Fish CUDA Paths:**
   - Create `/etc/fish/conf.d/cuda.fish`:
     ```fish
     if test -d /usr/local/cuda/bin
         fish_add_path -g /usr/local/cuda/bin
     end
     if test -d /usr/local/cuda/lib64
         set -gx LD_LIBRARY_PATH /usr/local/cuda/lib64 $LD_LIBRARY_PATH
     end
     ```
   - Create `/etc/profile.d/cuda.sh` for POSIX/login shells:
     ```sh
     [ -d /usr/local/cuda/bin ] && export PATH="/usr/local/cuda/bin${PATH:+:${PATH}}"
     [ -d /usr/local/cuda/lib64 ] && export LD_LIBRARY_PATH="/usr/local/cuda/lib64${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
     ```
   - Ensure `~/.config/fish/` is owned by `$TARGET_USER:$TARGET_USER`.

### 4.6 Rootless / Passwordless Flatpak Configuration
Eliminate openSUSE's `polkit-default-privs` root password prompts for Flatpak operations across both CLI and GNOME Software:
1. Ensure `$TARGET_USER` is a member of the `wheel` group:
   ```bash
   usermod -aG wheel "$TARGET_USER"
   ```
2. Create `/etc/polkit-1/rules.d/99-flatpak-wheel.rules`:
   ```javascript
   polkit.addRule(function(action, subject) {
       if (action.id.startsWith("org.freedesktop.Flatpak.") &&
           subject.isInGroup("wheel") && subject.active) {
           return polkit.Result.YES;
       }
   });
   ```
3. Append Flatpak overrides to `/etc/polkit-default-privs.local` (idempotently) and apply them:
   ```text
   org.freedesktop.Flatpak.app-install        yes
   org.freedesktop.Flatpak.app-update         yes
   org.freedesktop.Flatpak.runtime-install    yes
   org.freedesktop.Flatpak.runtime-update     yes
   org.freedesktop.Flatpak.modify-repo        yes
   ```
   Run `set_polkit_default_privs`.
4. Add Flathub as a `--user` remote for `$TARGET_USER`:
   ```bash
   sudo -u "$TARGET_USER" flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
   ```

### 4.7 Systemd Targets, Initramfs & Single Reboot
1. Enable core services and set graphical target:
   ```bash
   systemctl enable NetworkManager
   systemctl enable gdm
   systemctl set-default graphical.target
   ```
2. Rebuild initramfs so the NVIDIA G07 open kernel module loads cleanly on first boot:
   ```bash
   dracut -f
   ```
3. Print a concise summary banner (hostname, user shell, installed driver/CUDA status) and reboot cleanly unless `--no-reboot` was passed:
   ```bash
   systemctl reboot
   ```

---

## 5. Acceptance & Post-Reboot Verification Checklist
The agent must ensure that after the single automatic reboot completes, all of the following checks pass inside `gnome-console`:

| Check | Command | Expected Result |
| :--- | :--- | :--- |
| **Hostname** | `hostname` | Outputs `suse` |
| **Default Shell** | `echo $SHELL` | Outputs `/usr/bin/fish` |
| **Display Session** | `echo $XDG_SESSION_TYPE` | Outputs `wayland` |
| **NVIDIA Driver** | `nvidia-smi` | Displays the detected NVIDIA GPU on the G07 (`595+`) open kernel driver |
| **CUDA Compiler** | `nvcc --version` | Outputs `Cuda compilation tools, release 13.x` without manual PATH edits |
| **Passwordless Flatpak** | `flatpak install --user -y flathub org.gnome.Maps` | Installs without prompting for `root` password |
| **Core Utilities** | Launch via GNOME Overview | `chromium`, `gnome-text-editor`, `gnome-calculator`, `gnome-screenshot`, `gnome-tweaks`, `loupe`, and `file-roller` all launch cleanly |
| **No Bloat** | `rpm -q libreoffice evolution` | Both report `package ... is not installed` |