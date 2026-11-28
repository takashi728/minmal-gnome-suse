# Minimal GNOME on openSUSE Tumbleweed

The standalone [installer](install.sh) provisions a fresh x86-64 Tumbleweed system. The [provisioning spec](opensuse_tumbleweed_provisioning_spec.md) lists its flags and post-reboot checks.

## Maintainer workflow

Edit the Bash modules in `lib/`. `provision.sh` orders the provisioning steps, `plan.sh` computes choices from arguments and input text, and `config.sh` renders configuration separately from writing it. The remaining modules handle Zypper, desktop setup, and the lifetime of background workers.

Regenerate the standalone script after editing a module. Check the generated copy before committing.

```bash
bash scripts/build-install.sh
bash scripts/build-install.sh --check
```
