# Minimal GNOME on openSUSE Tumbleweed

Run on a fresh x86-64 openSUSE Tumbleweed installation. The installer reboots by default.

```bash
curl -fsSL https://raw.githubusercontent.com/takashi728/minmal-gnome-suse/main/install.sh | bash
```

Use `bash -s -- --no-reboot` to skip the reboot. CUDA options are `--skip-cuda` and `--full-cuda`.

For native codecs alone, use [install-codecs.sh](install-codecs.sh). Both installers accept `--skip-player` and `--strict`.

After editing `lib/`, run `bash scripts/build-install.sh`.
