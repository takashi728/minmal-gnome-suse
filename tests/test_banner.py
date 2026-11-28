import os
import shlex
import subprocess
import unittest
from pathlib import Path
from unicodedata import east_asian_width


ROOT = Path(__file__).resolve().parents[1]
ART = "\n".join((
    " ██████╗  ██████╗  ███████╗ ███╗   ██╗ ███████╗ ██╗   ██╗ ███████╗ ███████╗",
    "██╔═══██╗ ██╔══██╗ ██╔════╝ ████╗  ██║ ██╔════╝ ██║   ██║ ██╔════╝ ██╔════╝",
    "██║   ██║ ██████╔╝ █████╗   ██╔██╗ ██║ ███████╗ ██║   ██║ ███████╗ █████╗  ",
    "██║   ██║ ██╔═══╝  ██╔══╝   ██║╚██╗██║ ╚════██║ ██║   ██║ ╚════██║ ██╔══╝  ",
    "╚██████╔╝ ██║      ███████╗ ██║ ╚████║ ███████║ ╚██████╔╝ ███████║ ███████╗",
    " ╚═════╝  ╚═╝      ╚══════╝ ╚═╝  ╚═══╝ ╚══════╝  ╚═════╝  ╚══════╝ ╚══════╝",
    "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━",
    "  [ タンブルウィード ]  極限軽量構築  //  GNOME ・ NVIDIA ・ CUDA ・ FISH",
    "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━",
))


class Banner(unittest.TestCase):
    def render(self, *, terminal=False, no_color=None):
        env = os.environ.copy()
        env.pop("NO_COLOR", None)
        if no_color is not None:
            env["NO_COLOR"] = no_color
        command = ["bash", "-eu", "-c", "source lib/banner.sh; print_banner"]
        if terminal:
            # util-linux script gives only the renderer a terminal.
            command = ["script", "-qec", shlex.join(command), "/dev/null"]
        return subprocess.check_output(
            command, cwd=ROOT, env=env, stdin=subprocess.DEVNULL, text=True, encoding="utf-8"
        )

    def test_redirected_banner_matches_spec_and_fits_a_fresh_console(self):
        rendered = self.render()
        self.assertEqual(rendered, f"\n{ART}\n\n")
        for row in rendered.splitlines():
            width = sum(2 if east_asian_width(char) in ("W", "F") else 1 for char in row)
            self.assertLessEqual(width, 76)

    def test_terminal_applies_the_palette_to_the_specified_text(self):
        rows = ART.splitlines()
        white, green, red, cyan, dim, reset = (
            f"\033[{code}m" for code in ("1;37", "1;32", "1;31", "1;36", "2;37", "0")
        )
        expected = [f"{white}{row[:39]}{green}{row[39:]}{reset}" for row in rows[:6]]
        divider = f"{dim}{rows[6]}{reset}"
        expected.extend([
            divider,
            f"  {red}[ タンブルウィード ]{reset}  {white}極限軽量構築{reset}"
            f"  {dim}//{reset}  {cyan}GNOME ・ NVIDIA ・ CUDA ・ FISH{reset}",
            divider,
        ])
        self.assertEqual(self.render(terminal=True), "\n" + "\n".join(expected) + "\n\n")

    def test_no_color_suppresses_ansi_on_a_terminal(self):
        for value in ("", "1"):
            with self.subTest(value=value):
                self.assertEqual(self.render(terminal=True, no_color=value), f"\n{ART}\n\n")
