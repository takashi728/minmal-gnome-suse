import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / "install.sh"
CODECS = SCRIPT.with_name("install-codecs.sh")
FIXTURE = Path(__file__).with_name("host-command.sh")
BUILD = SCRIPT.parent / "scripts" / "build-install.sh"


class InstallerBuild(unittest.TestCase):
    def test_standalone_installer_matches_the_modules(self):
        result = subprocess.run(
            ["bash", BUILD, "--check"], text=True, capture_output=True
        )

        self.assertEqual(result.returncode, 0, result.stderr)


class InstallerCLI(unittest.TestCase):
    def test_help_works_from_a_stream_without_elevation(self):
        result = subprocess.run(
            ["bash", "-s", "--", "--help"],
            input=SCRIPT.read_text(),
            text=True,
            capture_output=True,
            check=True,
        )

        for flag in ("--no-reboot", "--skip-cuda", "--full-cuda"):
            self.assertIn(flag, result.stdout)

    def test_unknown_flag_fails_before_provisioning(self):
        result = subprocess.run(
            ["bash", SCRIPT, "--unknown"], text=True, capture_output=True
        )

        self.assertEqual(result.returncode, 2)
        self.assertIn("--unknown", result.stderr)


@unittest.skipUnless(shutil.which("bwrap"), "bubblewrap is required for host tests")
class Provisioning(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        probe = subprocess.run(
            ["bwrap", "--unshare-user", "--uid", "0", "--gid", "0",
             "--ro-bind", "/", "/", "/usr/bin/true"],
            capture_output=True, text=True,
        )
        if probe.returncode:
            raise unittest.SkipTest(probe.stderr.strip())

    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        for directory in ("bin", "etc/zypp", "home/alice", "local", "state"):
            (self.root / directory).mkdir(parents=True)
        for command in (
            "dracut", "findmnt", "flatpak", "gst-inspect-1.0", "hostnamectl", "rpm", "sdbootutil",
            "set_polkit_default_privs", "snapper", "sudo", "systemctl",
            "update-bootloader", "usermod", "zypper",
        ):
            (self.root / "bin" / command).symlink_to("/tmp/host-command")
        self.write("etc/os-release", "ID=opensuse-tumbleweed\n")
        self.write(
            "etc/passwd",
            "root:x:0:0:root:/root:/bin/bash\n"
            "nobody:x:65534:65534:Nobody:/:/usr/sbin/nologin\n"
            "alice:x:1000:100:Alice:/home/alice:/bin/bash\n",
        )
        self.write("etc/group", "root:x:0:\nusers:x:100:\nwheel:x:998:\n")
        self.write("etc/shells", "/bin/bash\n")
        self.write("etc/hosts", "127.0.0.1 localhost\n127.0.1.1 localhost old\n")
        self.write(
            "etc/zypp/zypp.conf",
            "[main]\n# solver.onlyRequires = false\n"
            "download.max_concurrent_connections = 3\n# multiversion =\n",
        )
        self.write("state/calls", "")

    def write(self, path, data):
        (self.root / path).write_text(data)

    def read(self, path):
        return (self.root / path).read_text()

    def run_installer(self, *flags, streamed=True, failure="", bootloader="grub2-efi",
                      script_text=None, as_root=True):
        command = [
            "bwrap", "--unshare-user", "--unshare-pid", "--die-with-parent",
            "--ro-bind", "/", "/", "--proc", "/proc", "--dev", "/dev",
            "--tmpfs", "/run", "--tmpfs", "/tmp", "--chdir", "/tmp",
            "--bind", str(self.root / "etc"), "/etc",
            "--bind", str(self.root / "home"), "/home",
            "--bind", str(self.root / "local"), "/usr/local",
            "--ro-bind", str(self.root / "bin"), "/tmp/test-bin",
            "--bind", str(self.root / "state"), "/tmp/test-state",
            "--ro-bind", str(FIXTURE), "/tmp/host-command",
            "--ro-bind", str(SCRIPT), "/tmp/install.sh",
            "--clearenv", "--setenv", "PATH", "/tmp/test-bin:/usr/bin:/bin",
            "--setenv", "HOME", "/root", "--setenv", "MOCK_FAILURE", failure,
            "--setenv", "MOCK_BOOTLOADER", bootloader,
            "--uid", "0" if as_root else "1000", "--gid", "0" if as_root else "100",
        ]
        command += ["bash", "-s", "--"] if streamed else ["bash", "/tmp/install.sh"]
        return subprocess.run(
            [*command, *flags],
            input=(SCRIPT.read_text() if script_text is None else script_text) if streamed else "",
            capture_output=True,
            text=True,
            timeout=15,
        )

    def test_stream_provisions_without_cuda_and_reboots_once(self):
        result = self.run_installer("--skip-cuda")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.count("[ タンブルウィード ]"), 1)
        calls = self.read("state/calls").splitlines()
        self.assertTrue(calls, result.stdout + result.stderr)
        self.assertEqual(calls[-1], "systemctl reboot")
        self.assertEqual(calls.count("systemctl reboot"), 1)
        self.assertTrue(any("--download-only" in call for call in calls))
        self.assertFalse(any("cuda-compiler" in call or ("addrepo" in call and call.endswith(" cuda")) for call in calls))
        self.assertIn("usermod -aG wheel -s /usr/bin/fish -- alice", calls)
        self.assertIn("flatpak remote-add --user --if-not-exists flathub "
                      "https://dl.flathub.org/repo/flathub.flatpakrepo", calls)
        self.assertEqual(self.read("etc/hosts"), "127.0.0.1 localhost\n127.0.1.1 suse\n")

    def test_failed_boot_worker_propagates_status_and_prevents_reboot(self):
        result = self.run_installer("--skip-cuda", failure="dracut")

        self.assertEqual(result.returncode, 23, result.stdout + result.stderr)
        self.assertIn("initramfs_rebuild failed", result.stderr)
        self.assertIn("dracut -f --regenerate-all", result.stderr)
        self.assertNotIn("systemctl reboot", self.read("state/calls"))

    def test_non_root_stream_hands_off_the_parsed_script_and_arguments(self):
        result = self.run_installer("--skip-cuda", "--no-reboot", as_root=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("sudo -v", self.read("state/calls"))
        self.assertIn(
            "sudo -E TARGET_USER=alice bash -s -- --skip-cuda --no-reboot",
            self.read("state/calls"),
        )

        result = self.run_installer(
            "--skip-cuda", "--no-reboot", script_text=self.read("state/elevated-script")
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Provisioning complete.", result.stdout)

    def test_full_cuda_selects_highest_minor_without_rebooting(self):
        result = self.run_installer(
            "--full-cuda", "--no-reboot", streamed=False, bootloader="grub2-bls"
        )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = self.read("state/calls")
        self.assertIn("cuda-toolkit-13-12", calls)
        self.assertNotIn("cuda-libraries-devel-", calls)
        self.assertIn("sdbootutil mkinitrd", calls)
        self.assertIn("sdbootutil update-all-entries", calls)
        self.assertNotIn("systemctl reboot", calls)

    def test_driver_metapackage_in_the_plan_prevents_install_and_reboot(self):
        result = self.run_installer("--skip-cuda", failure="cuda-in-plan")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Zypper selected a CUDA metapackage", result.stderr)
        self.assertNotIn("zypper --non-interactive --no-refresh install", self.read("state/calls"))
        self.assertNotIn("systemctl reboot", self.read("state/calls"))

    def test_rerun_preserves_user_configuration_and_does_not_duplicate_overrides(self):
        paths = ("etc/hosts", "etc/shells", "etc/zypp/zypp.conf",
                 "etc/polkit-default-privs/local", "etc/polkit-default-privs.local")
        result = self.run_installer("--skip-cuda", "--no-reboot")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        previous = [self.read(path) for path in paths]
        self.write("home/alice/.config/fish/config.fish", "set -gx TEST value\n")

        result = self.run_installer("--skip-cuda", "--no-reboot")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual([self.read(path) for path in paths], previous)
        self.assertEqual(
            self.read("home/alice/.config/fish/config.fish"), "set -gx TEST value\n"
        )

    def test_standalone_codecs_preserve_defaults_and_reuse_repo(self):
        config = self.root / "home/alice/.config"
        config.mkdir()
        (config / "chromium-flags.conf").write_text("--custom-flag\n")

        for _ in range(2):
            result = self.run_installer("--skip-player", script_text=CODECS.read_text())
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = self.read("state/calls")
        self.assertEqual(calls.count("addrepo "), 1)
        self.assertIn("modifyrepo --enable --refresh --gpgcheck --priority 90 packman-essentials", calls)
        self.assertNotIn("systemctl reboot", calls)
        self.assertFalse((config / "mpv").exists())
        self.assertEqual((config / "chromium-flags.conf").read_text(), "--custom-flag\n")

    def test_packman_skew_preserves_the_official_baseline(self):
        for failure in ("abi", "missing-rpm"):
            with self.subTest(failure=failure):
                result = self.run_installer(failure=failure, script_text=CODECS.read_text())
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("[WARN] Packman codecs deferred", result.stdout)
                self.assertNotIn("[ OK ] libavcodec62", result.stdout)
                self.assertTrue((self.root / "state/mpv").exists())

    def test_codec_failures_abort_before_reboot_or_vendor_switch(self):
        for failure, flags in (("abi", ["--strict"]), ("io", []), ("mesa-switch", [])):
            with self.subTest(failure=failure):
                result = self.run_installer("--skip-cuda", *flags, failure=failure)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("[FAIL]", result.stderr)
                self.assertFalse((self.root / "state/packman-codecs").exists())
                self.assertNotIn("systemctl reboot", self.read("state/calls"))
