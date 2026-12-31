"""Read-only checks for the Git revision and version of a future distribution.

Emit a private JSON record on stdout. No build, tag, upload or signing step.
Normal source builds do not need Git or release tags.
"""

import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import zipfile

from app_version import ROOT, sync_version
from check_product import BUNDLE, require

TARGETS = ("macos", "linux", "web", "windows", "ios", "apk", "appbundle")


def git(root, *args):
    """Read Git state without resolving partial or ambiguous tag names."""
    result = subprocess.run(["git", *args], cwd=root, capture_output=True)
    if result.returncode:
        raise ValueError(f"Git {args[0]} failed. Use a checkout with the release tag available.")
    return result.stdout


def preflight(root=ROOT):
    """Require this repository's exact tag and a clean, releasable source tree."""
    require(Path(git(root, "rev-parse", "--show-toplevel").decode().strip()).resolve()
            == root.resolve(), "Run from an OpenMeister40 checkout")
    version = sync_version(root)
    require(not version.prerelease.startswith("dev"), "Development builds cannot be released")
    require(not git(root, "status", "--porcelain=v1", "--untracked-files=all",
                    "--ignore-submodules=none"),
            "Uncommitted changes. Review git status before building for distribution.")
    commit = git(root, "rev-parse", "--verify", "HEAD^{commit}").decode().strip()
    try:
        tagged = git(root, "rev-parse", "--verify", f"refs/tags/{version.tag}^{{commit}}")
    except ValueError as error:
        raise ValueError(f"Missing release tag {version.tag}") from error
    require(tagged.decode().strip() == commit, f"HEAD does not match {version.tag}")
    return version, commit


def check_output(version, target, product):
    """Check native fields or Flutter's generated version data before recording a build."""
    if target in ("macos", "ios"):
        info = plistlib.loads((product / ("Contents" if target == "macos" else "")
                               / "Info.plist").read_bytes())
        require((info.get("CFBundleIdentifier"), info.get("CFBundleShortVersionString"),
                 info.get("CFBundleVersion")) == (BUNDLE, version.name, version.build),
                "Apple bundle identity or version differs from pubspec.yaml")
        executable = "OpenMeister" if target == "macos" else "Runner"
        folder = product / "Contents/MacOS" if target == "macos" else product
        require(info.get("CFBundleExecutable") == executable and (folder / executable).is_file(),
                "Missing or unexpected Apple executable")
    elif target in ("apk", "appbundle"):
        prefix = "base/" if target == "appbundle" else ""
        with zipfile.ZipFile(product) as archive:
            version.check_flutter(json.loads(archive.read(prefix + "assets/flutter_assets/version.json")))
    else:
        executable = {"linux": "openmeister40", "windows": "openmeister40.exe",
                      "web": "main.dart.js"}[target]
        require((product / executable).is_file(), f"Missing {executable}")
        assets = product if target == "web" else product / "data/flutter_assets"
        version.check_flutter(json.loads((assets / "version.json").read_bytes()))


def verify_release(target=None, product=None, root=ROOT):
    """Return the checked source revision and optional artifact version.

    A matching version alone cannot prove which commit produced a binary.
    Run the preflight and verification in the same clean checkout.
    """
    version, commit = preflight(root)
    result = {"application": "openmeister40", "version": version.display,
              "build": version.build, "commit": commit, "tag": version.tag}
    if target is not None:
        require(target in TARGETS and product is not None, "Expected a target and product path")
        check_output(version, target, product)
        result["target"] = target
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=TARGETS, nargs="?")
    parser.add_argument("product", type=Path, nargs="?",
                        help="app, bundle, web directory or Android file")
    args = parser.parse_args()
    if args.target and not args.product:
        parser.error("Provide the built product path after the target")
    print(json.dumps(verify_release(args.target, args.product), indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        sys.exit(f"Release check failed: {error}")
