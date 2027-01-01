#!/usr/bin/env bash
# Run from the clean beta tag after flutter build macos --release --no-pub.
# Only the staged copy is signed. No Developer ID, notarization or upload.
set -euo pipefail
umask 022

if [[ $# != 2 || ! -d "$1" || "$1" != *.app || "$2" != *.zip || -e "$2" || -L "$2" ]]; then
  echo 'Usage: FLUTTER_ROOT=/path/to/flutter bash tool/package_macos_beta.sh APP NEW.zip' >&2
  exit 1
fi
source_app=$1
out=$2
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter 3.50.4 SDK used for this build}"
cache="$FLUTTER_ROOT/bin/cache"

# Reuse the exact Git and native version gate. The stricter Developer ID
# distribution check remains separate and must never accept an ad hoc build.
python3 -B tool/release_check.py macos "$source_app"
python3 -B tool/check_macos.py "$source_app"
python3 -B - "$source_app" "$out" "$cache" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, "tool")
from app_version import read_version

source, output, cache = map(Path, sys.argv[1:])
if not read_version().prerelease.startswith("beta."):
    sys.exit("Ad hoc packaging is limited to beta tags.")
if source.resolve() in output.resolve().parents:
    sys.exit("Keep the output ZIP outside the input app.")
if json.loads((cache / "flutter.version.json").read_bytes())["flutterVersion"] != "3.50.4":
    sys.exit("Expected Flutter 3.50.4.")
license_file = cache / "artifacts/material_fonts/MaterialIcons_LICENSE.txt"
expected = "be698262aecd042c0de6f886cc0af622f8def446462026992cc530275d8a9e74"
if hashlib.sha256(license_file.read_bytes()).hexdigest() != expected:
    sys.exit("Unexpected Material Icons license. Review the SDK before packaging.")
PY

# Check both slices, including native assets. Never downgrade a signed release.
check_adhoc() {
  local bundle arch info
  for bundle in "$1" "$1"/Contents/Frameworks/*.framework; do
    codesign --verify --strict --deep --all-architectures "$bundle"
    for arch in arm64 x86_64; do
      info=$(codesign --display --verbose=4 --arch "$arch" "$bundle" 2>&1)
      if [[ "$info" != *Signature=adhoc* || "$info" != *'(adhoc)'* ]]; then
        echo "Expected ad hoc signing without hardened runtime on $bundle ($arch)" >&2
        exit 1
      fi
    done
  done
}
check_adhoc "$source_app"

mkdir -p "$(dirname "$out")"
work=$(mktemp -d "$(dirname "$out")/.macos-beta.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
app="$work/$(basename "$source_app")"
ditto --norsrc --noextattr --noacl --noqtn "$source_app" "$app"

# Framework links must stay inside this copy before any file is changed.
python3 -B - "$app" <<'PY'
from pathlib import Path
import sys

app = Path(sys.argv[1]).resolve()
for path in app.rglob("*"):
    if not path.is_symlink():
        continue
    if path.readlink().is_absolute() or app not in path.resolve(strict=True).parents:
        sys.exit(f"Unexpected bundle link at {path.relative_to(app)}")
PY

# Xcode can retain local Swift package paths in its native debug map.
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
xcrun strip -S "$app/Contents/MacOS/$exe"
resources="$app/Contents/Resources"
cp "$cache/artifacts/material_fonts/MaterialIcons_LICENSE.txt" "$resources/"
cp "$(dirname "$0")/MaterialIcons_NOTICE.txt" "$resources/"
codesign --force --sign - --timestamp=none --entitlements macos/Runner/Release.entitlements "$app"
check_adhoc "$app"

# Check compressed notices too. Flutter retains the generated registrant URI,
# so build in a temporary checkout outside your home folder.
python3 -B - "$app" <<'PY'
import gzip
from pathlib import Path
import sys

app = Path(sys.argv[1])
roots = ("/Users/", "/home/", "/var/folders/", str(Path.home()) + "/")
markers = [root.encode(enc).lower() for root in roots for enc in ("utf8", "utf-16le", "utf-16be")]
private_files = {".gm36", ".gm36memory", ".gm40", ".gm40memory", ".g36", ".gh",
                 ".gmp", ".syx", ".log", ".p12", ".pem", ".provisionprofile"}
for path in app.rglob("*"):
    if path.name.startswith(".") or path.suffix.lower() in private_files:
        sys.exit(f"Unexpected private file in app at {path.relative_to(app)}")
    if not path.is_file() or path.is_symlink():
        continue
    contents = path.read_bytes()
    if path.name == "NOTICES.Z":
        contents = gzip.decompress(contents)
    contents = contents.lower()
    if any(marker in contents for marker in markers):
        sys.exit(f"Private path in {path.relative_to(app)}. Rebuild in a clean temporary checkout.")
PY

# The standard packager validates both bundles and never overwrites a ZIP.
bash tool/package_macos.sh "$app" "$out"
