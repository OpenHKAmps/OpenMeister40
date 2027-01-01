"""Exercise the Debian and portable bundle preflight without native binaries."""

import gzip
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from app_version import read_version
import linux_deb_dependencies as deb
import package_linux_archive as package


class LinuxBundleTest(unittest.TestCase):
    def test_alsa_runtime_follows_native_shlibs_even_without_dt_needed(self):
        # Synthetic rows for both ABIs, including an irrelevant udeb.
        with tempfile.TemporaryDirectory() as folder:
            info = Path(folder)
            floors = {"amd64": "1.2.11", "arm64": "1.2.14"}
            for arch, floor in floors.items():
                (info / f"libasound2t64:{arch}.shlibs").write_text(
                    f"libasound 2 libasound2t64 (>= {floor})\n"
                    "udeb: libasound 2 libasound2-udeb\n"
                )
            for arch, floor in floors.items():
                with (
                    self.subTest(arch=arch),
                    patch.object(deb, "libraries", return_value=[]),
                    patch.object(deb, "output", return_value=f"installed {floor}") as query,
                    patch.object(deb.subprocess, "run") as compare,
                ):
                    result = deb.dependencies(info, arch, info=info)
                    self.assertEqual(result.split(", "), [
                        f"libasound2t64 (>= {floor})", "libegl1", "libgl1",
                        "libgles2", "shared-mime-info",
                    ])
                    query.assert_called_once_with(
                        "dpkg-query", "-W", "-f=${db:Status-Status} ${Version}", f"libasound2t64:{arch}"
                    )
                    compare.assert_called_once_with(
                        ["dpkg", "--compare-versions", floor, "ge", floor], check=True
                    )

    def test_alsa_provider_must_be_known_and_unique(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(deb, "libraries", return_value=[]):
            info = Path(folder)
            for rows in ("", "libasound 2 libasound2\n",
                         "libasound 2 libasound2t64\nlibasound 2 alternative\n"):
                (info / "libasound2t64:arm64.shlibs").write_text(rows)
                with (
                    self.subTest(rows=rows),
                    patch.object(deb, "output", return_value="installed 1.2.11"),
                    self.assertRaisesRegex(SystemExit, "libasound"),
                ):
                    deb.dependencies(info, "arm64", info=info)

    def test_target_uses_declared_floor_and_requires_all_providers(self):
        built = "libasound2t64 (>= 1.2.11)"
        target = "libasound2t64 (>= 1.2.14)"
        with patch.object(deb, "output", return_value="installed 1.2.14"), \
                patch.object(deb.subprocess, "run") as compare:
            deb.check_target(built, target, "arm64")
            compare.assert_called_once_with(
                ["dpkg", "--compare-versions", "1.2.14", "ge", "1.2.11"], check=True
            )
            with self.assertRaisesRegex(SystemExit, "providers"):
                deb.check_target(built, target + ", libegl1", "arm64")
            compare.side_effect = subprocess.CalledProcessError(1, "dpkg")
            with self.assertRaises(subprocess.CalledProcessError):
                deb.check_target("libasound2t64 (>= 1.3)", target, "arm64")
        with patch.object(deb, "output", return_value="config-files 1.2.14"):
            with self.assertRaisesRegex(SystemExit, "Missing"):
                deb.check_target(built, target, "arm64")

    def test_shared_preflight(self):
        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)

            def write(name, data):
                path = bundle / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)

            # Only the ELF class, byte order and machine are read.
            for name in [package.BINARY, *package.LIBRARIES]:
                write(name, b"\x7fELF\x02\x01" + bytes(12) + b"\x3e\x00")
            for name, source in package.METADATA.items():
                write(name, source.read_bytes())
            write("data/icudtl.dat", b"fixture")
            assets = "data/flutter_assets/"
            for name in package.ASSETS:
                write(assets + name, b"fixture")
            for name in ["lib/storage/LICENSE", "docs/capture-notice.txt"]:
                write(assets + name, (package.ROOT / name).read_bytes())
            write(assets + "NOTICES.Z", gzip.compress((package.ROOT / "LICENSE").read_bytes()))
            release = read_version()
            version = {"package_name": package.BINARY, "version": release.name,
                       "build_number": release.build}
            write(assets + "version.json", json.dumps(version).encode())

            def check(*flags):
                return subprocess.run(
                    [sys.executable, "-B", package.__file__, bundle, "x86_64", "--check-only", *flags],
                    capture_output=True, text=True, timeout=10,
                )

            clean = check()
            self.assertEqual(clean.returncode, 0, clean.stderr)
            # Reject an unapproved build even when the bundle is otherwise
            # valid. These tests must also pass on a clean release tag.
            with patch("release_check.verify_release", side_effect=ValueError("wrong tag")) as gate:
                with self.assertRaisesRegex(ValueError, "wrong tag"):
                    package.archive(bundle, "x86_64", bundle / "output", distribution=True)
                gate.assert_called_once_with("linux", bundle)
                self.assertFalse((bundle / "output").exists())

            for field, wrong in (
                ("package_name", "wrong-product"),
                ("version", release.name + ".0"),
                ("build_number", str(int(release.build) + 1)),
                ("build_number", int(release.build)),
                ("build_number", None),
            ):
                with self.subTest(field=field, value=wrong):
                    invalid = dict(version)
                    if wrong is None:
                        del invalid[field]
                    else:
                        invalid[field] = wrong
                    write(assets + "version.json", json.dumps(invalid).encode())
                    with self.assertRaisesRegex(ValueError, "version or identity"):
                        package.inspect_bundle(bundle, "x86_64")
                    with self.assertRaisesRegex(SystemExit, "version or identity"):
                        deb.libraries(bundle, "amd64")
            write(assets + "version.json", json.dumps(version).encode())
            extra = bundle / assets / "unreviewed.bin"
            extra.write_bytes(b"extra")
            rejected = check()
            self.assertNotEqual(rejected.returncode, 0)
            self.assertIn(extra.name, rejected.stderr)
            extra.unlink()
            (bundle / assets / "lib/storage/LICENSE").unlink()
            missing = check()
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("lib/storage/LICENSE", missing.stderr)


if __name__ == "__main__":
    unittest.main()
