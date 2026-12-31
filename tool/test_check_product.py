"""Run python3 -B tool/test_check_product.py. No native SDK or Git required."""

from pathlib import Path
import plistlib
import shutil
from tempfile import TemporaryDirectory
import unittest

import check_product as product


class ProductTest(unittest.TestCase):
    def test_missing_framework_outputs_break_incremental_signing(self):
        project = product.ROOT / "macos/Runner.xcodeproj/project.pbxproj"
        settings = project.read_text(encoding="utf-8")
        for name in ("App", "FlutterMacOS"):
            path = f"$(TARGET_BUILD_DIR)/$(FRAMEWORKS_FOLDER_PATH)/{name}.framework"
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "embed output"):
                product.check_embed_outputs(settings.replace(path, ""))

    def test_checked_in_product(self):
        product.check()

    def test_wrong_windows_receiver(self):
        # Only copy scanner inputs. Never edit the working tree or build output.
        with TemporaryDirectory() as folder:
            root = Path(folder)
            runner = root / "windows/runner"
            (runner / "resources").mkdir(parents=True)
            for relative in ("CMakeLists.txt", "runner/main.cpp", "runner/Runner.rc",
                             "runner/resources/app_icon.ico", "runner/flutter_window.cpp"):
                shutil.copyfile(product.ROOT / "windows" / relative, root / "windows" / relative)
            (runner / "document_product.h").write_text(
                "#define OPENMEISTER_DOCUMENT_PRODUCT 0\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "document receiver mode"):
                product.check_windows(root)

    def test_extra_apple_document_type(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            ios = root / "ios"
            runner = ios / "Runner"
            runner.mkdir(parents=True)
            for relative in ("Runner.xcodeproj", "Runner/Assets.xcassets"):
                shutil.copytree(product.ROOT / "ios" / relative, ios / relative)
            shutil.copytree(product.ROOT / "apple", root / "apple")
            for file in (product.ROOT / "ios/Runner").glob("*.swift"):
                shutil.copyfile(file, runner / file.name)
            info = plistlib.loads((product.ROOT / "ios/Runner/Info.plist").read_bytes())
            info.setdefault("CFBundleDocumentTypes", []).append(
                {"LSItemContentTypes": ["public.data"], "CFBundleTypeRole": "Viewer"})
            (runner / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError, "document"):
                product.check_apple(root, "ios")


if __name__ == "__main__":
    unittest.main()
