"""Offline AppImage tests. Native squashfs-tools add full round-trip coverage."""

import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from app_version import read_version
import package_linux_appimage as image
import package_linux_archive as bundle


def digest(data):
    return hashlib.sha256(data).hexdigest()


@unittest.skipUnless(os.name == "posix", "AppImage packaging requires POSIX modes")
class AppImageTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.source = self.root / "release bundle"
        self.output = self.root / "output"
        self.runtime = self.root / "runtime"
        self.license = self.root / "LICENSE"
        self.license.write_bytes(b"Synthetic license")
        elf = bytearray(64)
        elf[:7] = b"\x7fELF\x02\x01\x01"
        elf[16:20] = b"\x03\x00\x3e\x00"
        for name in [image.BINARY, *bundle.LIBRARIES]:
            self.write(name, elf)
        self.runner = self.source / image.BINARY
        self.runner.chmod(0o755)
        elf[8:11] = b"AI\x02"
        self.runtime.write_bytes(elf)
        self.override(image, "RUNTIMES", {"x86_64": digest(elf)})
        self.override(image, "LICENSE_SHA256", digest(self.license.read_bytes()))
        self.font = self.root / "MaterialIcons_LICENSE.txt"
        self.font.write_bytes(b"Synthetic font license")
        self.override(image, "FONT_SHA256", digest(self.font.read_bytes()))
        self.notice = self.root / "MaterialIcons_NOTICE.txt"
        self.notice.write_bytes(b"Material Icons by Google")
        for name, path in bundle.METADATA.items():
            self.write(name, path.read_bytes())
        self.write("data/icudtl.dat", b"Synthetic data")
        assets = "data/flutter_assets/"
        for key in bundle.ASSETS:
            self.write(assets + key, b"Synthetic asset")
        for key in ("lib/storage/LICENSE", "docs/capture-notice.txt"):
            self.write(assets + key, (bundle.ROOT / key).read_bytes())
        self.write(assets + "NOTICES.Z", gzip.compress((bundle.ROOT / "LICENSE").read_bytes()))
        version = read_version()
        self.version = assets + "version.json"
        self.write(self.version, json.dumps({
            "package_name": image.BINARY, "version": version.name, "build_number": version.build,
        }).encode())

    def override(self, obj, name, value):
        change = patch.object(obj, name, value)
        change.start()
        self.addCleanup(change.stop)

    def write(self, name, content):
        path = self.source / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)

    def test_runtime_license_and_wrong_architecture(self):
        self.license.write_bytes(b"Other license")
        with self.assertRaisesRegex(ValueError, "LICENSE"):
            image.read_runtime(self.runtime)
        self.runtime.write_bytes(b"Unpinned")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            image.read_runtime(self.runtime)
        self.runtime.write_bytes(b"\x7fELF\x02\x01\x01\0AI\x02" + bytes(7) + b"\xb7\0")
        self.override(image, "RUNTIMES", {"x86_64": digest(self.runtime.read_bytes())})
        with self.assertRaisesRegex(ValueError, "architecture"):
            image.read_runtime(self.runtime)

    def test_distribution_gate_precedes_output(self):
        with patch("release_check.verify_release", side_effect=ValueError("wrong source")) as gate:
            with self.assertRaisesRegex(ValueError, "wrong source"):
                image.build(self.source, self.runtime, self.output, distribution=True)
            gate.assert_called_once_with("linux", self.source)
        self.assertFalse(self.output.exists())

    @patch("release_check.verify_release")
    @patch.object(image, "libraries")
    @patch.object(subprocess, "check_output", return_value=b"INTERP")
    def test_distribution_pins_runtime_notices(self, readelf, libraries, gate):
        path = self.root / "APPIMAGE-NOTICES.txt"
        with self.assertRaises(FileNotFoundError):
            image.build(self.source, self.runtime, distribution=True)
        path.write_bytes(b"Changed")
        with self.assertRaisesRegex(ValueError, "APPIMAGE-NOTICES"):
            image.build(self.source, self.runtime, distribution=True)
        self.override(image, "NOTICES_SHA256", digest(path.read_bytes()))
        _, _, files = image.inspect(self.source, self.runtime, distribution=True)
        gate.assert_called_with("linux", self.source)
        self.assertEqual(files[f"{image.DOCS}/notices/{path.name}"], path.read_bytes())

    def test_check_only_rejects_wrong_product_machine_and_permissions(self):
        self.runner.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "executable bit"):
            image.build(self.source, self.runtime)
        self.runner.chmod(0o755)
        saved = self.runner.read_bytes()
        self.runner.write_bytes(saved[:18] + b"\xb7\0")
        with self.assertRaisesRegex(ValueError, "x86_64"):
            image.build(self.source, self.runtime)
        self.runner.write_bytes(saved)
        self.write(self.version, b'{"package_name":"other"}')
        with self.assertRaisesRegex(ValueError, "identity"):
            image.build(self.source, self.runtime)

    @patch.object(image, "libraries")
    @patch.object(subprocess, "check_output", return_value=b"INTERP")
    def test_layout_modes_license_and_untouched_arguments(self, readelf, libraries):
        self.assertIsNone(image.build(self.source, self.runtime))
        self.assertFalse(self.output.exists())
        libraries.assert_called_once_with(self.source, "amd64")
        name, _, files = image.inspect(self.source, self.runtime)
        self.assertTrue(name.endswith("-Linux-x86_64.AppImage"))
        self.assertEqual(files[".DirIcon"], files[f"{image.BUNDLE}.png"])
        self.assertIn(f"Exec={image.BINARY} %F".encode(), files[f"{image.BUNDLE}.desktop"])
        self.assertEqual(files[f"{image.DOCS}/LICENSE"], (bundle.ROOT / "LICENSE").read_bytes())
        self.assertEqual(files[f"{image.DOCS}/notices/AppImage-LICENSE"], self.license.read_bytes())
        for path in (self.font, self.notice):
            self.assertEqual(files[f"{image.DOCS}/notices/{path.name}"], path.read_bytes())
        self.assertNotIn(f"{image.DOCS}/README.md", files)
        self.assertIn("usr/bin/data/flutter_assets/NOTICES.Z", files)
        self.assertNotIn("usr/bin/lib/libgtk-3.so.0", files)
        self.assertNotIn("usr/bin/lib/libasound.so.2", files)
        root = self.root / "app dir"
        image.stage(root, files)
        image.verify(root, files)
        runner = root / image.RUNNER
        self.assertEqual(stat.S_IMODE(runner.stat().st_mode), 0o755)
        runner.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "Bad AppImage file"):
            image.verify(root, files)
        runner.chmod(0o755)
        runner.write_bytes(b"Changed")
        with self.assertRaisesRegex(ValueError, "Bad AppImage file"):
            image.verify(root, files)
        # Execute a synthetic probe only. Neither the runtime nor a product is run.
        runner.write_bytes(b'#!/bin/sh\nprintf "%s\\n" "$@"\n')
        args = ["relative path with spaces", "--option", "literal*"]
        result = subprocess.run(["/bin/sh", root / "AppRun", *args], cwd=self.root,
                                env={"PATH": os.defpath}, text=True,
                                capture_output=True, check=True)
        self.assertEqual(result.stdout.splitlines(), args)

    def test_unexpected_missing_and_linked_files_are_rejected(self):
        root = self.root / "AppDir"
        files = {"AppRun": image.APPRUN, "LICENSE": b"notice"}
        image.stage(root, files)
        (root / "extra").write_bytes(b"stale")
        with self.assertRaisesRegex(ValueError, "extra"):
            image.verify(root, files)
        (root / "extra").unlink()
        (root / "LICENSE").unlink()
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            image.verify(root, files)
        (root / "LICENSE").symlink_to(self.license)
        with self.assertRaisesRegex(ValueError, "LICENSE"):
            image.verify(root, files)

    @patch.object(image, "libraries")
    @patch.object(subprocess, "check_output", return_value=b"INTERP")
    def test_arm64_uses_archive_spelling(self, readelf, libraries):
        for binary in [self.runtime, self.runner, *(self.source / f for f in bundle.LIBRARIES)]:
            data = bytearray(binary.read_bytes())
            data[18:20] = b"\xb7\0"
            binary.write_bytes(data)
        self.override(image, "RUNTIMES", {"arm64": digest(self.runtime.read_bytes())})
        name, _, _ = image.inspect(self.source, self.runtime)
        self.assertTrue(name.endswith("-Linux-arm64.AppImage"))
        libraries.assert_called_once_with(self.source, "arm64")

    @patch.object(image, "libraries")
    @patch.object(subprocess, "check_output", return_value=b"INTERP")
    def test_check_only_requires_font_license_and_notice(self, readelf, libraries):
        self.notice.write_bytes(b" ")
        with self.assertRaisesRegex(ValueError, "attribution"):
            image.build(self.source, self.runtime)
        self.font.write_bytes(b"Unknown license")
        with self.assertRaisesRegex(ValueError, "Icons license"):
            image.build(self.source, self.runtime)

    @unittest.skipUnless(shutil.which("mksquashfs") and shutil.which("unsquashfs"),
                         "squashfs-tools not installed")
    @patch.object(image, "libraries")
    @patch.object(subprocess, "check_output", return_value=b"INTERP")
    def test_reproducible_no_clobber(self, readelf, libraries):
        first = image.build(self.source, self.runtime, self.output)
        original = first.read_bytes()
        self.assertTrue(original.startswith(self.runtime.read_bytes() + b"hsqs"))
        self.assertEqual(stat.S_IMODE(first.stat().st_mode), 0o755)
        with self.assertRaisesRegex(ValueError, "overwrite"):
            image.build(self.source, self.runtime, self.output)
        self.assertEqual(first.read_bytes(), original)
        os.utime(self.runner, (123456, 123456))
        with patch.dict(os.environ, SOURCE_DATE_EPOCH="456789"):
            second = image.build(self.source, self.runtime, self.root / "second")
        self.assertEqual(second.read_bytes(), original)


if __name__ == "__main__":
    unittest.main()
