"""Exercise distribution checks with temporary Git repositories and fake builds."""

import json
from pathlib import Path
import plistlib
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest
import zipfile

from app_version import ROOT, sync_version
import release_check as release


class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "Source tree"
        self.root.mkdir()
        self.destination = Path(folder.name) / "Output"
        self.git("init", "--quiet")
        for key, value in (("user.name", "Test"), ("user.email", "test@example.invalid"),
                           ("commit.gpgsign", "false"), ("tag.gpgsign", "false")):
            self.git("config", key, value)
        for name in ("lib/app_version.dart", "windows/runner/Runner.rc"):
            (self.root / name).parent.mkdir(parents=True)
            shutil.copyfile(ROOT / name, self.root / name)
        (self.root / ".gitignore").write_text("build/\n")
        self.set_version("beta.21")
        self.metadata = json.dumps({
            "package_name": "openmeister40", "version": "2.4.0", "build_number": "21",
        })

    def set_version(self, label):
        self.spec = self.root / "pubspec.yaml"
        self.spec.write_text(f"version: 2.4.0+21\nopenmeister_prerelease: {label}\n")
        self.version = sync_version(self.root, write=True)
        self.git("add", ".")
        self.git("commit", "-qm", label)

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def test_requires_exact_tag_in_this_repository(self):
        self.git("branch", self.version.tag)
        self.git("tag", "v2.4.0")
        with self.assertRaisesRegex(ValueError, "Missing release tag"):
            release.preflight(self.root)
        self.git("tag", "-a", self.version.tag, "-m", "Test annotated tag")
        self.assertEqual(release.preflight(self.root), (self.version, self.git("rev-parse", "HEAD")))
        with self.assertRaisesRegex(ValueError, "checkout"):
            release.preflight(self.root / "lib")
        self.git("commit", "-qm", "different commit", "--allow-empty")
        with self.assertRaisesRegex(ValueError, "HEAD does not match"):
            release.preflight(self.root)

    def test_dirty_worktrees_and_ignored_output(self):
        self.git("tag", self.version.tag)
        ignored = self.root / "build"
        ignored.mkdir()
        (ignored / "ignored").touch()
        release.preflight(self.root)
        stray = self.root / "untracked.dart"
        stray.touch()
        with self.assertRaisesRegex(ValueError, "Uncommitted"):
            release.preflight(self.root)
        stray.unlink()
        self.spec.write_text(self.spec.read_text() + "# modified\n")
        with self.assertRaisesRegex(ValueError, "Uncommitted"):
            release.preflight(self.root)
        self.git("add", "pubspec.yaml")
        with self.assertRaisesRegex(ValueError, "Uncommitted"):
            release.preflight(self.root)

    def test_dev_tag_does_not_authorize_a_release(self):
        self.set_version("dev.1")
        self.git("tag", self.version.tag)
        with self.assertRaisesRegex(ValueError, "Development builds"):
            release.preflight(self.root)

    def test_checked_revision_is_private_and_web_version_must_match(self):
        self.git("tag", self.version.tag)
        self.destination.mkdir()
        (self.destination / "main.dart.js").touch()
        meta = self.destination / "version.json"
        meta.write_text(self.metadata)
        record = release.verify_release("web", self.destination, self.root)
        self.assertEqual(record, {
            "application": "openmeister40", "version": "2.4.0-beta.21",
            "tag": "v2.4.0-beta.21", "build": "21", "target": "web",
            "commit": self.git("rev-parse", "HEAD"),
        })
        self.assertEqual(meta.read_text(), self.metadata)
        self.assertEqual(len(list(self.destination.iterdir())), 2)
        meta.write_text(self.metadata.replace("21", "20"))
        with self.assertRaisesRegex(ValueError, "version or identity"):
            release.verify_release("web", self.destination, self.root)

    def test_apple_version_checks(self):
        for target, executable in [("macos", "OpenMeister"), ("ios", "Runner")]:
            with self.subTest(target=target):
                product = self.destination / target
                folder = product / "Contents" if target == "macos" else product
                binary = folder / "MacOS" if target == "macos" else folder
                binary.mkdir(parents=True)
                (binary / executable).touch()
                info = dict(CFBundleIdentifier=release.BUNDLE, CFBundleExecutable=executable,
                            CFBundleShortVersionString="2.4.0", CFBundleVersion="21")
                plist = folder / "Info.plist"
                plist.write_bytes(plistlib.dumps(info))
                release.check_output(self.version, target, product)
                plist.write_bytes(plistlib.dumps({**info, "CFBundleVersion": "1"}))
                with self.assertRaisesRegex(ValueError, "identity or version"):
                    release.check_output(self.version, target, product)

    def test_android_and_desktop_metadata(self):
        for target, prefix in [("apk", ""), ("appbundle", "base/")]:
            with self.subTest(target=target):
                product = self.root / target
                with zipfile.ZipFile(product, "w") as archive:
                    archive.writestr(prefix + "assets/flutter_assets/version.json", self.metadata)
                release.check_output(self.version, target, product)
        for target, exe in [("windows", "openmeister40.exe"), ("linux", "openmeister40")]:
            with self.subTest(target=target):
                product = self.destination / target
                assets = product / "data/flutter_assets"
                assets.mkdir(parents=True)
                (assets / "version.json").write_text(self.metadata)
                (product / exe).touch()
                release.check_output(self.version, target, product)
                (product / exe).unlink()
                with self.assertRaisesRegex(ValueError, "Missing"):
                    release.check_output(self.version, target, product)


if __name__ == "__main__":
    unittest.main()
