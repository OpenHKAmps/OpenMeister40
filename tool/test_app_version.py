"""Check version parsing and generated labels without Flutter or native SDKs."""

from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from app_version import read_version, sync_version


NATIVE = "version: 2.10.0+47\n"
WINDOWS = """#define VERSION_AS_NUMBER FLUTTER_VERSION_MAJOR,FLUTTER_VERSION_MINOR,FLUTTER_VERSION_PATCH,FLUTTER_VERSION_BUILD
#define VERSION_AS_NUMBER 2,10,0,47
#define VERSION_AS_STRING FLUTTER_VERSION
#define VERSION_AS_STRING "2.10.0+47"
"""


class AppVersionTest(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.pubspec = self.root / "pubspec.yaml"
        self.dart = self.root / "lib/app_version.dart"
        self.rc = self.root / "windows/runner/Runner.rc"
        self.dart.parent.mkdir()
        self.rc.parent.mkdir(parents=True)
        self.rc.write_text(WINDOWS, encoding="utf-8")

    def test_checked_in_sources(self):
        self.assertEqual(sync_version(), read_version())

    def test_public_and_package_versions(self):
        for label, display, debian in [
            (None, "2.10.0", "2.10.0-1"),
            ("dev", "2.10.0-dev", "2.10.0~dev-1"),
            ("dev.12", "2.10.0-dev.12", "2.10.0~dev12-1"),
            ("beta.47", "2.10.0-beta.47", "2.10.0~beta47-1"),
            ("rc.3", "2.10.0-rc.3", "2.10.0~rc3-1"),
        ]:
            with self.subTest(label=label):
                source = NATIVE + "nested:\n  version: 9.9.9+1\n"
                if label:
                    source += f"openmeister_prerelease: {label}  # public label\n"
                self.pubspec.write_text(source, encoding="utf-8")
                version = sync_version(self.root, write=True)
                self.assertEqual((version.name, version.build), ("2.10.0", "47"))
                self.assertEqual(version.display, display)
                self.assertEqual(version.tag, "v" + display)
                self.assertEqual(version.debian, debian)
                dart = self.dart.read_text(encoding="utf-8")
                self.assertIn(f"const String appVersion = '{display}';", dart)
                self.assertNotIn("+47", dart)
                self.assertEqual(self.rc.read_text(encoding="utf-8"), WINDOWS)

    def test_one_beta_number_drives_all_labels(self):
        original = ("version: 1.0.0+2  # numeric platform fields\n"
                    "openmeister_prerelease: beta.2\n")
        self.pubspec.write_text(original, encoding="utf-8")
        current = sync_version(self.root, write=True)
        self.assertEqual(current.display, "1.0.0-beta.2")
        self.assertEqual(current.debian, "1.0.0~beta2-1")
        self.assertEqual(current.tag, "v1.0.0-beta.2")

        # A beta bump changes just one field. CI and packaging reject drift.
        edited = original.replace("beta.2", "beta.3")
        self.pubspec.write_text(edited, encoding="utf-8")
        for check in (read_version, sync_version):
            with self.assertRaisesRegex(ValueError, "Stale pubspec.yaml"):
                check(self.root)
        self.assertEqual(self.pubspec.read_text(encoding="utf-8"), edited)
        updated = sync_version(self.root, write=True)
        self.assertEqual(self.pubspec.read_text(encoding="utf-8"), edited.replace("+2", "+3"))
        self.assertEqual(updated, read_version(self.root))
        self.assertEqual(updated.build, "3")
        self.assertIn("'1.0.0-beta.3'", self.dart.read_text(encoding="utf-8"))
        self.assertIn("1,0,0,3", self.rc.read_text(encoding="utf-8"))
        self.assertIn('"1.0.0+3"', self.rc.read_text(encoding="utf-8"))

    def test_missing_duplicate_or_invalid_fields(self):
        for source in [
            "", "name: openmeister40\n", "version:  # empty\n",
            NATIVE * 2, NATIVE + "openmeister_prerelease: dev\n" * 2,
            "version: 2.10.0+47#suffix\n",
            NATIVE + "openmeister_prerelease: beta.2#suffix\n",
        ]:
            with self.subTest(source=source), self.assertRaises(ValueError):
                self.pubspec.write_text(source, encoding="utf-8")
                read_version(self.root)
        for native in ["1.2", "1.2.3", "1.2.3-beta.1+2", "01.2.3+1",
                       "1.2.3+0", "1.2.3+01", "1.2.3+build"]:
            with self.subTest(native=native), self.assertRaises(ValueError):
                self.pubspec.write_text(f"version: {native}\n", encoding="utf-8")
                read_version(self.root)
        for label in ["", "stable", "alpha.1", "beta", "rc", "dev.0",
                      "beta.01", "beta.65536", "rc.-1", "rc.2+47"]:
            with self.subTest(label=label), self.assertRaises(ValueError):
                self.pubspec.write_text(NATIVE + f"openmeister_prerelease: {label}\n",
                                        encoding="utf-8")
                read_version(self.root)

    def test_windows_version_fields_are_unsigned_16_bit_integers(self):
        self.pubspec.write_text(
            "version: 65535.65535.65535+65535  # maximum values\n",
            encoding="utf-8",
        )
        version = sync_version(self.root, write=True)
        self.assertEqual(version.display, "65535.65535.65535")
        self.assertIn("VERSION_AS_NUMBER 65535,65535,65535,65535",
                      self.rc.read_text(encoding="utf-8"))
        for native in ["65536.0.0+1", "1.65536.0+1", "1.0.65536+1", "1.0.0+65536"]:
            with self.subTest(native=native), self.assertRaises(ValueError):
                self.pubspec.write_text(f"version: {native}\n", encoding="utf-8")
                read_version(self.root)

    def test_check_is_read_only_and_regeneration_is_idempotent(self):
        self.pubspec.write_text(NATIVE, encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "app_version.dart"):
            sync_version(self.root)
        self.assertFalse(self.dart.exists())
        version = sync_version(self.root, write=True)
        generated = self.dart.read_text(encoding="utf-8")
        for path, expected, stale in [
            (self.dart, generated, generated.replace("2.10.0", "2.9.0")),
            (self.rc, WINDOWS, WINDOWS.replace("2,10,0,47", "2,10,0,46")),
            (self.rc, WINDOWS, WINDOWS.replace("2.10.0+47", "2.9.0+46")),
        ]:
            with self.subTest(stale=stale):
                path.write_text(stale, encoding="utf-8")
                with self.assertRaisesRegex(ValueError, path.name):
                    sync_version(self.root)
                self.assertEqual(path.read_text(encoding="utf-8"), stale)
                self.assertEqual(sync_version(self.root, write=True), version)
                self.assertEqual(path.read_text(encoding="utf-8"), expected)
                self.assertEqual(sync_version(self.root), version)

        paths = (self.pubspec, self.dart, self.rc)
        before = [path.stat().st_mtime_ns for path in paths]
        sync_version(self.root, write=True)
        self.assertEqual([path.stat().st_mtime_ns for path in paths], before)

    def test_missing_or_duplicate_windows_fallback_stops_generation(self):
        self.pubspec.write_text(NATIVE, encoding="utf-8")
        for count in [0, 2]:
            for fallback in WINDOWS.splitlines(keepends=True):
                if "FLUTTER_VERSION" in fallback:
                    continue
                with self.subTest(fallback=fallback, count=count):
                    resource = WINDOWS.replace(fallback, fallback * count)
                    self.rc.write_text(resource, encoding="utf-8")
                    with self.assertRaisesRegex(ValueError, "Windows"):
                        sync_version(self.root, write=True)
                    self.assertFalse(self.dart.exists())
                    self.assertEqual(self.rc.read_text(encoding="utf-8"), resource)

    def test_flutter_metadata_must_match_native_fields(self):
        self.pubspec.write_text(NATIVE + "openmeister_prerelease: rc.3\n", encoding="utf-8")
        version = read_version(self.root)
        data = dict(package_name="openmeister40", version="2.10.0", build_number="47")
        version.check_flutter(data)
        for wrong in [None, {}, dict(data, package_name="other"),
                      dict(data, version=version.display), dict(data, build_number="3")]:
            with self.subTest(wrong=wrong), self.assertRaises(ValueError):
                version.check_flutter(wrong)


if __name__ == "__main__":
    unittest.main()
