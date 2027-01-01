#!/usr/bin/env bash
# Package an already built macOS app. No account, upload or signing operation.
set -euo pipefail
umask 022
repo=$(cd "$(dirname "$0")/.." && pwd)
app=${1:?Pass an OpenMeister.app path and destination ZIP}
out=${2:?Pass a new ZIP path}
if [[ $# != 2 || "$out" != *.zip || -e "$out" || -L "$out" ]]; then
  echo 'Choose a new .zip path. This tool never replaces an archive.' >&2
  exit 1
fi
python3 -B "$repo/tool/check_product.py"
python3 -B "$repo/tool/check_macos.py" "$app"
mkdir -p "$(dirname "$out")"
work=$(mktemp -d "$(dirname "$out")/.macos-package.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

# ditto preserves the versioned framework links. Discard workstation metadata.
ditto --norsrc --noextattr --noacl --noqtn "$app" "$work/OpenMeister.app"
chmod -R u+rwX,go+rX,go-w "$work/OpenMeister.app"
ditto --norsrc --noextattr --noacl --noqtn -c -k --keepParent \
  "$work/OpenMeister.app" "$work/release.zip"
ditto -x -k "$work/release.zip" "$work/test"
python3 -B "$repo/tool/check_macos.py" "$work/test/OpenMeister.app"
# A same-filesystem link creates the destination atomically without clobbering it.
ln "$work/release.zip" "$out"
shasum -a 256 "$out"
echo 'ZIP verification complete. Signing identity, notarization and launch are separate checks.'
