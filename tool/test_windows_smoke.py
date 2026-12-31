"""Exercise the real PowerShell source checks without a Windows guest.

Run python3 -B tool/test_windows_smoke.py with PowerShell 7 on PATH. The
fixtures use only the runner inputs read by the smoke test. Nothing is built.
"""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("pwsh"), "PowerShell 7 is required")
class WindowsSmokeSourceTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.tree = Path(temporary.name) / "Source with spaces"
        for name in (
            "tool/windows_smoke.ps1",
            "lib/main.dart",
            "pubspec.yaml",
            "windows/runner/single_instance.cpp",
            "windows/runner/CMakeLists.txt",
            "windows/CMakeLists.txt",
            "windows/runner/document_product.h",
            "windows/runner/main.cpp",
            "windows/runner/Runner.rc",
        ):
            destination = self.tree / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, destination)

    def check(self, *, failure=None, extra=()):
        result = subprocess.run(
            [
                "pwsh", "-NoProfile", "-NonInteractive", "-File",
                self.tree / "tool/windows_smoke.ps1",
                "-CheckSourceOnly", *extra,
            ],
            cwd=self.tree.parent,
            env={**os.environ, "POWERSHELL_TELEMETRY_OPTOUT": "1", "NO_COLOR": "1",
                 "POWERSHELL_UPDATECHECK": "Off"},
            capture_output=True,
            text=True,
            timeout=30,
        )
        output = result.stdout + result.stderr
        self.assertFalse((self.tree / "build").exists())
        self.assertNotIn("PASS Windows smoke test", output)
        if failure is None:
            self.assertEqual(result.returncode, 0, output)
            self.assertIn("PASS gm40 Windows source identity only", output)
        else:
            self.assertNotEqual(result.returncode, 0, output)
            self.assertIn(failure, output)

    def test_default_runner(self):
        self.check()
        self.check(failure="Use -RunTests only", extra=("-RunTests",))

    def test_rejects_wrong_resource(self):
        rc = self.tree / "windows/runner/Runner.rc"
        rc.write_text(rc.read_text().replace("openmeister40.exe", "wrong.exe"))
        self.check(failure="Unexpected OriginalFilename")

    def test_rejects_another_dart_entry_point(self):
        (self.tree / "lib/main.dart").write_text("void main() {}")
        self.check(failure="Unexpected Dart entry point")

    def test_rejects_wrong_document_receiver(self):
        header = self.tree / "windows/runner/document_product.h"
        header.write_text("#define OPENMEISTER_DOCUMENT_PRODUCT -1")
        self.check(failure="Unexpected document receiver")


if __name__ == "__main__":
    unittest.main()
