"""Inspect a built or re-extracted app. Does not launch, modify, sign or upload it."""

import argparse
import gzip
from pathlib import Path
import plistlib
import re
import subprocess
import sys

from app_version import sync_version
from check_product import BINARY, BUNDLE, NAME, ROOT, require
from release_check import verify_release


def check_signatures(app, frameworks, distribution=False):
    """A valid ad hoc seal alone cannot establish that dyld can load a framework."""
    runtime = re.search(r"flags=0x[0-9a-f]+\([^)]*\bruntime\b", app) is not None

    def team(info):
        match = re.search(r"^TeamIdentifier=([A-Z0-9]+)$", info, re.M)
        return match[1] if match else None

    if runtime:
        require(team(app) and "Signature=adhoc" not in app,
                "Hardened Runtime requires a signing team for the bundled frameworks")
        for name, signature in frameworks.items():
            require(team(app) == team(signature),
                    f"{name} does not share the app signing team")
    if distribution:
        require(runtime and "Authority=Developer ID Application:" in app,
                "Public distribution needs a Developer ID Application signature and Hardened Runtime")
        for name, info in {"app": app, **frameworks}.items():
            require("Timestamp=" in info and "Authority=Developer ID Application:" in info,
                    f"{name} needs a timestamped Developer ID Application signature")


def command(*args):
    result = subprocess.run(args, capture_output=True, check=False)
    if result.returncode:
        raise ValueError(f"{args[0]} failed: {result.stderr.decode(errors='replace').strip()}")
    return result.stdout, result.stderr


def signing_info(path):
    command("/usr/bin/codesign", "--verify", "--deep", "--strict", path)
    _, info = command("/usr/bin/codesign", "--display", "--verbose=4", path)
    return info.decode()


def universal(path):
    architectures, _ = command("/usr/bin/lipo", "-archs", path)
    require(set(architectures.decode().split()) == {"arm64", "x86_64"},
            f"{path.name} must contain arm64 and x86_64")


def check_app(bundle, distribution=False):
    app = bundle.resolve(strict=True)
    require(app.name == f"{NAME}.app", "Unexpected macOS app name")
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleExecutable"] == NAME,
            "Incorrect app identity")
    version = sync_version()
    if distribution:
        verify_release("macos", app)
    require((info["CFBundleShortVersionString"], info["CFBundleVersion"]) == (version.name, version.build),
            "Version differs from pubspec")
    require(info.get("NSLocalNetworkUsageDescription"), "Missing wireless permission description")
    source = plistlib.loads((ROOT / "macos/Runner/Info.plist").read_bytes())
    for key in ("CFBundleDocumentTypes", "UTImportedTypeDeclarations"):
        require(info.get(key) == source.get(key), f"{key} differs from source")
    universal(contents / "MacOS" / NAME)
    signature = signing_info(app)
    data, _ = command("/usr/bin/codesign", "--display", "--entitlements", "-", "--xml", app)
    entitlements = plistlib.loads(data)
    expected = plistlib.loads((ROOT / "macos/Runner/Release.entitlements").read_bytes())
    for key, value in expected.items():
        require(entitlements.get(key) == value, f"Incorrect entitlement {key}")
    for key in ("get-task-allow", "cs.disable-library-validation", "cs.allow-unsigned-executable-memory"):
        require(not entitlements.get(f"com.apple.security.{key}"), f"Unexpected entitlement {key}")
    embedded = contents / "Frameworks"
    frameworks = {}
    for framework in sorted(embedded.glob("*.framework")):
        universal(framework / framework.stem)
        frameworks[framework.name] = signing_info(framework)
    require({"FlutterMacOS.framework", "App.framework"} <= set(frameworks),
            "Required Flutter frameworks missing")
    check_signatures(signature, frameworks, distribution)
    assets = embedded / "App.framework/Resources/flutter_assets"
    notices = gzip.decompress((assets / "NOTICES.Z").read_bytes()).decode()
    project = (ROOT / "LICENSE").read_text().strip()
    require(notices.count(project) == 1 and f"{BINARY}\n\n{project}" in notices,
            "Incorrect project license registration")
    for asset in ("lib/storage/LICENSE", "docs/capture-notice.txt"):
        require((assets / asset).read_bytes() == (ROOT / asset).read_bytes(),
                f"Missing or mismatched {asset}")
    kind = "Developer ID signing" if distribution else "local package"
    print(f"{NAME} {version.display} {kind} checks passed ({BUNDLE}, universal, {len(frameworks)} frameworks).")
    print("Runtime launch and notarization are separate checks.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--distribution", action="store_true",
                        help="Require a clean tagged checkout and Developer ID signatures")
    args = parser.parse_args()
    try:
        check_app(args.bundle, args.distribution)
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as error:
        sys.exit(f"Package rejected: {error}")
