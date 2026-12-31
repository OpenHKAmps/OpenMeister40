"""Read the app version from pubspec.yaml and synchronize source fallbacks.

The two top-level fields use a deliberately small, unquoted syntax so the
source checks can run before Flutter or third-party packages are installed.
"""

import argparse
from dataclasses import dataclass
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
NUMBER = r"(?:0|[1-9][0-9]*)"
NATIVE = rf"({NUMBER}\.{NUMBER}\.{NUMBER})\+([1-9][0-9]*)"
PRERELEASE = r"(?:dev|(?:dev|beta|rc)\.[1-9][0-9]*)"


@dataclass(frozen=True)
class Version:
    """On a beta, the platform field mirrors the public beta number."""

    name: str
    build: str
    prerelease: str = ""

    @property
    def display(self):
        return self.name + ("-" + self.prerelease if self.prerelease else "")

    @property
    def tag(self):
        return "v" + self.display

    @property
    def debian(self):
        suffix = "~" + self.prerelease.replace(".", "") if self.prerelease else ""
        return self.name + suffix + "-1"

    def check_flutter(self, data):
        """Check the version.json emitted by Flutter for this target."""
        if not isinstance(data, dict) or any(data.get(k) != v for k, v in {
            "package_name": "openmeister40",
            "version": self.name,
            "build_number": self.build,
        }.items()):
            raise ValueError("Unexpected Flutter release version or identity")


def _manifest(root):
    """Return the public version and the corresponding native manifest."""
    source = (root / "pubspec.yaml").read_text(encoding="utf-8")

    def field(key):
        values = re.findall(rf"^{key}[ \t]*:[ \t]*(.*)$", source, re.M)
        if len(values) > 1:
            raise ValueError(f"Duplicate {key} in pubspec.yaml")
        return re.split(r"[ \t]+#", values[0], maxsplit=1)[0].strip() if values else None

    native = re.fullmatch(NATIVE, field("version") or "")
    if not native:
        raise ValueError("Expected version: MAJOR.MINOR.PATCH+BUILD in pubspec.yaml")
    # Windows FILEVERSION uses four unsigned 16-bit integers.
    if any(int(n) > 65535 for n in [*native[1].split("."), native[2]]):
        raise ValueError("Windows version components cannot exceed 65535")
    label = field("openmeister_prerelease")
    if label is not None and not re.fullmatch(PRERELEASE, label):
        raise ValueError("Use dev, dev.N, beta.N or rc.N, or omit openmeister_prerelease")
    name, number = native.groups()
    if label and label.startswith("beta."):
        number = label.split(".")[1]
        if int(number) > 65535:
            raise ValueError("The beta number cannot exceed 65535")
        # Preserve comments and spacing. The beta label is the only counter.
        source = re.sub(r"^(version[ \t]*:[ \t]*[0-9.]+\+)[0-9]+",
                        rf"\g<1>{number}", source, flags=re.M)
    return Version(name, number, label or ""), source


def read_version(root=ROOT):
    """Packaging must never consume a stale Flutter version."""
    version, expected = _manifest(root)
    if (root / "pubspec.yaml").read_text(encoding="utf-8") != expected:
        raise ValueError("Stale pubspec.yaml. Run python3 -B tool/app_version.py --write")
    return version


def sync_version(root=ROOT, *, write=False):
    """Check generated literals by default. Only --write changes source."""
    version, manifest = _manifest(root)
    dart = root / "lib/app_version.dart"
    generated = (
        "// Generated from pubspec.yaml by tool/app_version.py --write.\n"
        "// Keep the build number and source revision out of the editor.\n\n"
        "/// Public version shared by Settings and the license page.\n"
        f"const String appVersion = '{version.display}';\n"
    )
    # The Windows SDK supplies FLUTTER_VERSION during a normal build. Keep
    # the fallback for resource-only builds in sync without touching macros.
    rc = root / "windows/runner/Runner.rc"
    resource = rc.read_text(encoding="utf-8")
    for pattern, value in [
        (r"VERSION_AS_NUMBER [0-9,]+", "VERSION_AS_NUMBER " +
         version.name.replace(".", ",") + "," + version.build),
        (r'VERSION_AS_STRING "[^"]*"', f'VERSION_AS_STRING "{version.name}+{version.build}"'),
    ]:
        resource, count = re.subn(rf"^#define {pattern}$", "#define " + value, resource, flags=re.M)
        if count != 1:
            raise ValueError("Expected one Windows version fallback per field")
    for path, expected in [(root / "pubspec.yaml", manifest), (dart, generated), (rc, resource)]:
        if path.is_file() and path.read_text(encoding="utf-8") == expected:
            continue
        if not write:
            raise ValueError(f"Stale {path.name}. Run python3 -B tool/app_version.py --write")
        path.write_text(expected, encoding="utf-8")
    return version


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--write", action="store_true", help="sync the Flutter, Dart and Windows versions")
    modes.add_argument("--debian", action="store_true", help="print the Debian package version")
    args = parser.parse_args()
    try:
        current = sync_version(write=args.write)
        print(current.debian if args.debian else current.display)
    except (OSError, ValueError) as error:
        sys.exit(f"Version check failed: {error}")
