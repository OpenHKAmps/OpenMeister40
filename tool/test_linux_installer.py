"""Offline checks for the Linux one-line installer. Never contact a release server."""

import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest


APP = "OpenMeister40"
COMMAND = APP.lower()
INSTALLER = Path(__file__).resolve().parents[1] / "web" / "install.sh"
SOURCE = INSTALLER.read_text(encoding="utf-8")
IMAGE = '#!/bin/sh\nprintf "%s\\n" "$@"\n'


class InstallerSourceTest(unittest.TestCase):
    def test_pinned_release(self):
        self.assertIn(f"    app={APP}\n", SOURCE)
        self.assertIn(f"    command_name={COMMAND}\n", SOURCE)
        for pin in ("x86_sha", "arm_sha", "icon_sha"):
            self.assertRegex(SOURCE, rf"(?m)^    {pin}=[0-9a-f]{{64}}$")
        self.assertIn(
            f"https://openhkamps.github.io/{APP}/install.sh",
            (INSTALLER.parents[1] / "README.md").read_text(encoding="utf-8"),
        )


@unittest.skipUnless(sys.platform.startswith("linux"), "Requires Linux coreutils")
class InstallerTest(unittest.TestCase):
    def setUp(self):
        sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(sandbox.cleanup)
        root = Path(sandbox.name)
        self.home = root / "test user"
        self.data = root / "desktop data"
        self.dest = self.home / ".local/opt" / COMMAND
        self.launch = self.home / ".local/bin" / COMMAND
        self.menu = self.data / f"applications/org.openhkamp.{COMMAND}.desktop"
        self.log = root / "downloads"
        self.env = dict(
            HOME=str(self.home),
            XDG_DATA_HOME=str(self.data),
            PATH=f"{root}:/usr/bin:/bin",
            LOG=str(self.log),
        )
        # Exercise the piped script with real file operations and local fixtures.
        for name, body in {
            "id": 'echo "${UID_FIXTURE:-1000}"',
            "uname": 'if [ "$1" = -s ]; then echo Linux; else echo "${CPU:-x86_64}"; fi',
            "curl": r"""
while [ "$#" -gt 0 ] && [ "$1" != --output ]; do shift; done
[ "$#" = 3 ] || exit 2
echo "$3" >> "$LOG"
case "$3" in
    *.AppImage) printf '%s' "$IMAGE" > "$2" ;;
    *.png) [ "${FAIL:-}" != icon ] || exit 22; printf icon > "$2" ;;
    *) exit 2 ;;
esac""",
        }.items():
            command = root / name
            command.write_text("#!/bin/sh\n" + body + "\n")
            command.chmod(0o755)
        self.script = SOURCE
        for pin, content in (
            ("x86_sha", IMAGE),
            ("arm_sha", IMAGE),
            ("icon_sha", "icon"),
        ):
            digest = hashlib.sha256(content.encode()).hexdigest()
            self.script = re.sub(
                rf"{pin}=[0-9a-f]{{64}}", f"{pin}={digest}", self.script
            )

    def install(self, *args, error=None, **settings):
        env = {**self.env, "IMAGE": IMAGE, **settings}
        result = subprocess.run(
            ["sh", "-s", "--", *args],
            env=env,
            input=self.script,
            capture_output=True,
            text=True,
        )
        if error is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)

    def test_install_update_launch_and_remove(self):
        for cpu, arch in (
            ("x86_64", "x86_64"),
            ("amd64", "x86_64"),
            ("arm64", "arm64"),
            ("aarch64", "arm64"),
        ):
            self.install(CPU=cpu)
            url = self.log.read_text().splitlines()[-2]
            self.assertTrue(
                url.startswith(
                    f"https://github.com/OpenHKAmps/{APP}/releases/download/v"
                )
            )
            self.assertTrue(url.endswith(f"-Linux-{arch}.AppImage"))
        self.assertIn(f'Exec="{self.launch}" %F', self.menu.read_text())
        path = "a library with spaces"
        self.assertEqual(
            subprocess.check_output([self.launch, path], env=self.env, text=True),
            path + "\n",
        )
        library = self.data / "library"
        library.write_text("keep")
        self.install("--uninstall")
        self.assertFalse(self.dest.exists())
        self.assertFalse(self.launch.is_symlink())
        self.assertFalse(self.menu.is_symlink())
        self.assertEqual(library.read_text(), "keep")

    def test_failed_update_preserves_installation(self):
        self.install()
        image = self.dest / "editor.AppImage"
        image.write_text("previous")
        self.install(IMAGE="corrupt", error="SHA-256 mismatch")
        self.install(FAIL="icon", error="Could not download icon.png")
        self.assertEqual(image.read_text(), "previous")
        self.assertTrue(self.menu.is_file())
        self.assertTrue(self.launch.is_file())
        self.assertEqual(list(self.dest.parent.iterdir()), [self.dest])

    def test_reject_conflicts_and_unsupported_hosts_before_downloading(self):
        self.install(CPU="i386", error="Supported Linux processors")
        self.install(UID_FIXTURE="0", error="without sudo")
        self.launch.parent.mkdir(parents=True)
        self.launch.symlink_to("unrelated")
        self.install(error="Another installation")
        self.install("--uninstall", error="Another installation")
        self.assertEqual(os.readlink(self.launch), "unrelated")
        self.launch.unlink()
        self.dest.mkdir(parents=True)
        self.install(error="unmanaged")
        self.install("--uninstall", error="unmanaged")
        self.assertTrue(self.dest.is_dir())
        self.assertFalse(self.log.exists())


if __name__ == "__main__":
    unittest.main()
