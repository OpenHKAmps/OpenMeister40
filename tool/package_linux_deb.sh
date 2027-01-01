#!/usr/bin/env bash
# Package a native Flutter release. Build on Ubuntu 24.04 for both targets.
set -euo pipefail
export LC_ALL=C
umask 022
repo=$(cd "$(dirname "$0")/.." && pwd)
gate=()
paths=()
for arg in "$@"; do
  case "$arg" in
    --distribution) gate=(--distribution) ;;
    -*) echo "Unknown option: $arg" >&2; exit 2 ;;
    *) paths+=("$arg") ;;
  esac
done
if (( ${#paths[@]} != 2 )); then
  echo "Usage: $0 [--distribution] BUNDLE OUTPUT_DIRECTORY" >&2
  exit 2
fi
if (( ${#gate[@]} )) || [[ -n ${MATERIAL_NOTICES:-} ]]; then
  if [[ ${MATERIAL_NOTICES:-} != /* ]]; then
    echo 'Set MATERIAL_NOTICES to the absolute directory containing the Material Icons notices.' >&2
    exit 1
  fi
  for file in MaterialIcons_LICENSE.txt MaterialIcons_NOTICE.txt; do
    if [[ ! -f "$MATERIAL_NOTICES/$file" || ! -s "$MATERIAL_NOTICES/$file" ]]; then
      echo "Missing or empty $file" >&2
      exit 1
    fi
  done
fi
bundle=$(realpath "${paths[0]}")
out=${paths[1]}
arch=$(dpkg --print-architecture)
version=$(python3 -B "$repo/tool/app_version.py" --debian)
id=org.openhkamp.openmeister40
name="openmeister40_${version}_${arch}.deb"
# shellcheck source=/dev/null
source /etc/os-release
case "${ID:-}:${VERSION_ID:-}" in
  ubuntu:24.04|debian:13) ;;
  *) echo 'Package on Ubuntu 24.04 or Debian 13.' >&2; exit 1 ;;
esac
[[ -x "$bundle/openmeister40" && -s "$bundle/data/icudtl.dat" ]]
[[ -s "$bundle/data/flutter_assets/NOTICES.Z" ]]
# Apply the portable package's asset, license and file allowlist before
# copying anything from the bundle into the staging directory.
python3 -B "$repo/tool/package_linux_archive.py" "$bundle" "${arch/amd64/x86_64}" --check-only "${gate[@]}"
deps=$(python3 -B "$repo/tool/linux_deb_dependencies.py" "$bundle")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
root="$work/root"
app="$root/usr/lib/openmeister40"
doc="$root/usr/share/doc/openmeister40"
mkdir -p "$app" "$doc" "$root/usr/bin" "$root/DEBIAN"
cp -R "$bundle"/{openmeister40,data,lib} "$app/"
ln -s ../lib/openmeister40/openmeister40 "$root/usr/bin/openmeister40"

# Require the exact desktop metadata distributed with this product.
for file in "applications/$id.desktop" "mime/packages/$id.xml" "icons/hicolor/512x512/apps/$id.png"; do
  cmp "$repo/linux/desktop/${file##*/}" "$bundle/share/$file"
  install -Dm644 "$bundle/share/$file" "$root/usr/share/$file"
done
cp "$repo/LICENSE" "$doc/copyright"
cp "$repo/lib/storage/LICENSE" "$doc/storage-LICENSE"
cp "$repo/docs/capture-notice.txt" "$doc/"
if [[ -n ${MATERIAL_NOTICES:-} ]]; then
  # Check the actual staged bytes. Flutter can omit the font license from NOTICES.Z.
  install -m644 "$MATERIAL_NOTICES"/MaterialIcons_{LICENSE,NOTICE}.txt "$doc/"
  (
    cd "$doc"
    echo 'be698262aecd042c0de6f886cc0af622f8def446462026992cc530275d8a9e74  MaterialIcons_LICENSE.txt' | sha256sum --check -
    [[ -s MaterialIcons_NOTICE.txt ]]
  )
fi
find "$root" -type d -exec chmod 755 {} +
find "$root" -type f -exec chmod 644 {} +
chmod 755 "$app/openmeister40"
(
  cd "$root"
  find usr -type f -print0 | sort -z | xargs -0 md5sum > DEBIAN/md5sums
)
cat > "$root/DEBIAN/control" <<EOF
Package: openmeister40
Version: $version
Architecture: $arch
Maintainer: OpenMeister contributors <local@openmeister.invalid>
Homepage: https://github.com/OpenHKAmps/OpenMeister40
Section: sound
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: $deps
Recommends: desktop-file-utils, hicolor-icon-theme, libgl1-mesa-dri
Description: Independent GrandMeister Deluxe 40 editor
 Edit and organize presets and open memory libraries or SysEx banks.
EOF
# Clamp input timestamps for repeatable builds even after copying the bundle.
export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1767225600}
find "$root" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
dpkg-deb --root-owner-group --threads-max=1 -Zxz -z3 --build "$root" "$work/$name"
mkdir -p "$out"
install -m644 "$work/$name" "$out/$name"
sha256sum "$out/$name"
