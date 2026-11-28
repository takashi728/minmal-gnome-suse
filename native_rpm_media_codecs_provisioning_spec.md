# Specification: Surgical Native RPM Media Codecs (`packman-essentials`) for openSUSE Tumbleweed

## 1. Overview & Goal

Build a modular, idempotent Bash provisioning script (`install-codecs.sh`)—usable standalone via `curl -fsSL <RAW_SCRIPT_URL> | bash` or sourced as a module inside the main Tumbleweed provisioning pipeline—that enables full, smooth multimedia playback using **native RPMs only** (**Approach 2**).

The script must deliver seamless web streaming (H.264, HEVC/H.265, AAC, WebRTC, Twitch, YouTube, X/Twitter in native `chromium`) and local high-bitrate media playback (4K HDR, MKV, AV1, FLAC, DTS/AC3) **without** installing `opi`, **without** adding the full Packman repository, and **without** performing a broad system-wide vendor switch that destabilizes Mesa, PipeWire, or GNOME during `zypper dup`.

The main installer includes this stage. To provision an existing Tumbleweed desktop independently, run:

```bash
curl -fsSL https://raw.githubusercontent.com/takashi728/minmal-gnome-suse/main/install-codecs.sh | bash
```

For a local checkout, `source ./install-codecs.sh` exposes `install_codecs [--skip-player] [--strict]`.

---

## 2. Color-Coded Terminal Status & Warning Standard

The script **must** implement distinct, high-contrast ANSI color formatting so the user can immediately differentiate active execution steps, informational status, successful completions, rolling-release warnings, and fatal errors.

### 2.1 Required Color Palette & Logging Helpers

Define and use the following standardized logging functions throughout the script (automatically disabling escape codes if `NO_COLOR` is set or `stdout` is not a TTY):

| Log Level | Function | Color | ANSI Escape | Prefix Tag | Usage |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Step / Stage** | `log_step` | **Bold Cyan** | `\033[1;36m` | `[STEP]` | Major phase headers and progress transitions |
| **Status / Info** | `log_info` | **Blue** | `\033[0;34m` | `[INFO]` | Repository checks, package resolution details, current status |
| **Success** | `log_ok` | **Bold Green** | `\033[1;32m` | `[ OK ]` | Completed steps, verified RPM swaps, healthy checks |
| **Warning** | `log_warn` | **Bold Yellow** | `\033[1;33m` | `[WARN]` | Rolling ABI skew alerts, non-fatal skips, `zypper dup` advisories |
| **Error** | `log_err` | **Bold Red** | `\033[1;31m` | `[FAIL]` | Fatal repo failures, lock timeouts, unrecoverable exit errors |

### 2.2 Visual Summary Banner

At the end of execution, print a color-coded summary box showing:
* **Green (`[ OK ]`)** for every active native codec component (`chromium-ffmpeg-extra`, `libavcodec-full`, GStreamer plugins, OpenH264, `mpv`).
* **Yellow (`[WARN]`)** advisory notice reminding the user how Zypper vendor stickiness handles future `sudo zypper dup` snapshots when `packman-essentials` mirrors lag by 24–48 hours.

---

## 3. Execution Contract & `curl | bash` Safety

1. **Stream-Safe Entrypoint:**
   * Wrap all execution logic inside `main()` and invoke `main "$@"` on the final line so `bash` buffers the complete script before running `zypper`.
2. **Privilege & Target User Resolution:**
   * If `$EUID -ne 0`, validate `sudo -v` upfront, maintain a background `sudo` keep-alive loop until exit, and re-exec under `sudo -E bash` while preserving `TARGET_USER`.
   * If invoked via `curl ... | sudo bash`, resolve `TARGET_USER="${SUDO_USER:-}"` (falling back to the first `UID >= 1000` user in `/etc/passwd`).
3. **Supported CLI Flags:**
   * `--skip-player`: Install only the codec libraries and skip installing the native `mpv` video player.
   * `--strict`: Exit immediately with `[FAIL]` (red) if `packman-essentials` has a temporary rolling ABI mismatch with Tumbleweed instead of downgrading to a `[WARN]` (yellow) deferral.
4. **Error Handling:**
   * Use `set -Eeuo pipefail` with an `ERR` trap invoking `log_err` with the failing line number, command, and exit code.

---

## 4. Repository & Surgical Native RPM Specification

### 4.1 Pre-Flight Snapper Checkpoint
* If `snapper` is installed and Btrfs root is active, create a pre-change rollback snapshot:
  ```bash
  snapper create --description "Pre-Codecs-Provision" --userdata "important=yes" || true
  ```

### 4.2 Add `packman-essentials` Only (Priority `90`)
* **CRITICAL CONSTRAINT:** Never add the root Packman repository (`/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/`) and never run `zypper dup --from packman-essentials`.
* Add only the `Essentials` sub-repository idempotently with priority `90` (higher priority than the official default of `99`; scope transactions explicitly):
  ```bash
  log_step "Configuring packman-essentials repository (priority 90)..."
  if ! zypper repos | grep -q "packman-essentials"; then
      zypper addrepo -cfp 90 'https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/Essentials/' packman-essentials
  else
      log_info "packman-essentials repository already present; verifying priority..."
      zypper modifyrepo --enable --refresh --gpgcheck --priority 90 packman-essentials
  fi
  ZYPP_PCK_PRELOAD=1 zypper --non-interactive --gpg-auto-import-keys refresh packman-essentials
  ```

### 4.3 Surgical Codec RPM Installation
Package names in the example below describe the requested components. On current Tumbleweed, Chromium uses system FFmpeg. Packman’s versioned `libavcodec` RPM provides `libavcodec-full`. The installer selects the ABI required by the installed media packages and includes a separate `chromium-ffmpeg-extra` only when Essentials publishes it. Official repositories supply GStreamer libav on snapshots where Essentials omits it. A solver preview checks vendor changes, including version-matched FFmpeg runtime dependencies, before the install.

Install **only** the targeted codec packages from `packman-essentials` using `--no-recommends` and `--allow-vendor-change` so Zypper switches only these exact libraries and leaves Mesa, PipeWire, and GNOME on official openSUSE vendors:

```bash
log_step "Installing surgical native RPM codecs from packman-essentials..."
ZYPP_PCK_PRELOAD=1 zypper --non-interactive install \
  --no-recommends \
  --allow-vendor-change \
  --from packman-essentials \
  chromium-ffmpeg-extra \
  libavcodec-full \
  gstreamer-plugins-libav \
  gstreamer-plugins-bad-codecs \
  gstreamer-plugins-ugly-codecs
```

### 4.4 Official OSS Baseline Codecs & Native Media Player
The installer provisions the official baseline first to identify the required FFmpeg ABI. It selects the OpenH264 GStreamer capability and lets RPM dependencies choose the matching OpenH264 library. The library suffix in the example varies by snapshot.

Install official OpenH264 support (for WebRTC and H.264 fallback) and `mpv` (lightweight native hardware-accelerated player that links directly against `libavcodec-full`) from official openSUSE repositories:

```bash
log_step "Installing official OpenH264 and native media player..."
PACKAGES=(libopenh264-7 gstreamer-plugin-openh264)
if [[ "${SKIP_PLAYER:-false}" != "true" ]]; then
    PACKAGES+=(mpv)
fi

ZYPP_PCK_PRELOAD=1 zypper --non-interactive install --no-recommends "${PACKAGES[@]}"
```

### 4.5 User Hardware-Acceleration Defaults (`chromium` & `mpv`)
Configure clean, non-invasive user defaults owned by `$TARGET_USER` so native `chromium` and `mpv` utilize Wayland and GPU hardware video decoding smoothly:

1. **Chromium Wayland & Smooth Playback Flags (`~/.config/chromium-flags.conf`):**
   * Create `/home/$TARGET_USER/.config/chromium-flags.conf` if it does not already exist:
     ```text
     --ozone-platform-hint=auto
     --enable-features=WaylandWindowDecorations
     ```
   Current openSUSE Chromium launches with the defaults in `/etc/chromium/chromium.conf`. Its wrapper reads `CHROMIUM_USER_FLAGS` and leaves the optional flags file unused. The installer preserves the distribution’s Wayland and video decoding defaults.
2. **`mpv` Hardware Decoding (`~/.config/mpv/mpv.conf`):**
   * If `mpv` was installed and `~/.config/mpv/mpv.conf` does not exist, write:
     ```ini
     hwdec=auto-safe
     vo=gpu-next
     profile=fast
     ```
3. Ensure `/home/$TARGET_USER/.config` and its subdirectories are owned by `$TARGET_USER:$TARGET_USER`.

---

## 5. Handling Tumbleweed Rolling ABI Skew (Warning vs. Error Behavior)

Because openSUSE Tumbleweed is a rolling release, `ffmpeg` / `libavcodec` major versions occasionally land in official Tumbleweed 24–48 hours before `packman-essentials` finishes rebuilding `libavcodec-full` or `chromium-ffmpeg-extra`:

1. Wrap the `packman-essentials` `zypper install` call in a solver-check handler.
2. If `zypper` exits with a dependency/ABI conflict code (`4` or `104`):
   * If `--strict` is set: call `log_err` (Bold Red) and exit non-zero.
   * By default: call `log_warn` (Bold Yellow) with a clear explanation that Tumbleweed recently bumped its core FFmpeg ABI and `packman-essentials` is syncing, then proceed to install the official OpenH264 and `mpv` packages so the desktop setup completes cleanly without aborting.
3. Always print a **Bold Yellow (`[WARN]`)** advisory at the end of the run:
   > `If a future 'sudo zypper dup' reports a temporary libavcodec/chromium-ffmpeg-extra conflict, wait 24h for packman-essentials mirrors to sync rather than allowing a vendor downgrade back to crippled OSS codecs.`

---

## 6. Post-Install Verification Checklist

| Check | Command | Expected Result |
| :--- | :--- | :--- |
| **Repo Priority** | `zypper lr -p \| grep packman-essentials` | Enabled with priority `90`; full Packman is absent |
| **Chromium / FFmpeg Codecs** | `rpm -q --whatprovides --qf '%{NAME} -> %{VENDOR}\n' libavcodec-full` | Installed and supplied by `http://packman.links2linux.de` |
| **GStreamer Codecs** | `gst-inspect-1.0 libav \| head -n 5` | Outputs `Plugin Details: Name libav` without missing symbol errors |
| **Web Video Playback** | Open Twitch / YouTube / X video in native `chromium` | Plays H.264/HEVC video and AAC audio smoothly |
| **System Integrity** | `rpm -q --qf '%{NAME} -> %{VENDOR}\n' Mesa pipewire` | Both remain strictly on `openSUSE` vendor |
