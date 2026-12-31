#!/usr/bin/env bash
# Standalone, headless Flutter debug host. No app installation or launch.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
case "${1:-}" in
  ""|--help|-h)
    echo 'Usage: tool/probe/check.sh --list or --preview'
    echo '       tool/probe/check.sh --input NAME --input-id ID --output NAME --output-id ID'
    echo '       tool/probe/check.sh --check-slots --input NAME --input-id ID --output NAME --output-id ID'
    echo '       tool/probe/check.sh --faceplate SECONDS --input NAME --input-id ID --output NAME --output-id ID'
    echo '       tool/probe/check.sh --workstation SECONDS --input NAME --input-id ID --output NAME --output-id ID'
    echo '       tool/probe/check.sh --wmi-host HOST [--wmi-port PORT]'
    exit 0 ;;
esac
products="$PWD/build/macos/Build/Products/Debug"
plugin="$products/flutter_midi_command_darwin.o"
if [[ ! -f "$plugin" ]]; then
  echo 'Run flutter build macos --debug first.' >&2
  exit 1
fi
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
contents="$temp/Probe.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundleName</key><string>Probe</string>
<key>CFBundleIdentifier</key><string>org.openhkamp.openmeister40.probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSLocalNetworkUsageDescription</key><string>Read the selected WMI-1 amplifier.</string>
</dict></plist>
PLIST
xcrun swiftc -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$products" \
  tool/probe/main.swift "$plugin" -o "$contents/MacOS/Probe"
flutter build bundle --no-pub --debug --target-platform darwin \
  --target tool/probe/main.dart --asset-dir "$contents/Resources/flutter_assets" \
  --depfile "$temp/assets.d"
export OPENMEISTER_REVISION
OPENMEISTER_REVISION=$(git rev-parse HEAD)
if [[ -n "$(git status --porcelain -- tool/probe lib pubspec.lock)" ]]; then
  OPENMEISTER_REVISION="$OPENMEISTER_REVISION-dirty"
fi
"$contents/MacOS/Probe" "$@"
