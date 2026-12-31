#!/usr/bin/env bash
# Verify the exact archive against its input without installing or running it.
set -euo pipefail
export LC_ALL=C
repo=$(cd "$(dirname "$0")/.." && pwd)
bundle=$(realpath "${1:?Pass the release bundle directory and deb file}")
deb=$(realpath "${2:?Pass the deb file}")
arch=$(dpkg --print-architecture)
version=$(python3 -B "$repo/tool/app_version.py" --debian)
id=org.openhkamp.openmeister40
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
root="$work/unpacked"
app="$root/usr/lib/openmeister40"
doc="$root/usr/share/doc/openmeister40"
share="$root/usr/share"

python3 -B "$repo/tool/package_linux_archive.py" "$bundle" "${arch/amd64/x86_64}" --check-only
[[ $(dpkg-deb -f "$deb" Package) == openmeister40 ]]
[[ $(dpkg-deb -f "$deb" Architecture) == "$arch" ]]
[[ $(dpkg-deb -f "$deb" Version) == "$version" ]]
dpkg-deb --contents "$deb" | awk '$2 != "root/root" {print; bad=1} END {exit bad}'
dpkg-deb -R "$deb" "$root"
[[ $(ls "$root/DEBIAN") == $'control\nmd5sums' ]]
(cd "$root" && md5sum --quiet --strict -c DEBIAN/md5sums)
for item in openmeister40 lib data; do
  diff -qr "$bundle/$item" "$app/$item"
done
launcher="$root/usr/bin/openmeister40"
[[ $(ls -A "$root/usr/bin") == openmeister40 ]]
[[ -L "$launcher" && -x "$launcher" && $(realpath "$launcher") == "$app/openmeister40" ]]
cmp "$repo/LICENSE" "$doc/copyright"
cmp "$repo/lib/storage/LICENSE" "$doc/storage-LICENSE"
cmp "$repo/docs/capture-notice.txt" "$doc/capture-notice.txt"
for file in "applications/$id.desktop" "mime/packages/$id.xml" "icons/hicolor/512x512/apps/$id.png"; do
  cmp "$repo/linux/desktop/${file##*/}" "$share/$file"
  cmp "$bundle/share/$file" "$share/$file"
done
desktop="$share/applications/$id.desktop"
grep -Fxq 'Exec=openmeister40 %F' "$desktop"
grep -Fxq "Icon=$id" "$desktop"
grep -Fxq 'MimeType=application/x-gm40memory;application/x-openmeister40-sysex;' "$desktop"
if command -v desktop-file-validate >/dev/null; then
  desktop-file-validate "$desktop"
else
  echo 'desktop-file-validate unavailable. Checked exact desktop fields.'
fi
XDG_DATA_HOME="$share" update-mime-database "$share/mime"
grep -Fxq 'application/x-gm40memory' "$share/mime/types"
grep -Fxq 'application/x-openmeister40-sysex' "$share/mime/types"
deps=$(dpkg-deb -f "$deb" Depends)
[[ "$deps" == *'libasound2t64 (>= 1.2.14)'* && "$deps" == *'libgtk-3-0t64 ('* ]]
for graphics in libegl1 libgl1 libgles2; do
  [[ ", $deps, " == *", $graphics, "* ]]
done
[[ "$deps" == "$(python3 -B "$repo/tool/linux_deb_dependencies.py" "$app")" ]]
# Check the runner and the AOT library independently using unpacked copies.
case "$arch" in
  arm64) machine='\x3e\x00' ;;
  amd64) machine='\xb7\x00' ;;
  *) exit 1 ;;
esac
for target in lib/libapp.so openmeister40; do
  printf '%b' "$machine" | dd of="$app/$target" bs=1 seek=18 conv=notrunc status=none
  if python3 -B "$repo/tool/linux_deb_dependencies.py" "$app" >"$work/negative" 2>&1; then
    echo "Wrong-architecture $target accepted" >&2
    exit 1
  fi
  grep -Fq "${target##*/}: expected $arch ELF64" "$work/negative"
  echo "Rejected foreign $target on $arch."
  cp "$bundle/$target" "$app/$target"
done
dpkg-deb -f "$deb"
sha256sum "$deb"
echo "Verified $arch package and foreign ELF rejection without installation."
