#!/usr/bin/env bash
# Run after a debug macOS build. Reuse the actual locally built MIDI plugin,
# but put all harness code and assets outside the application bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
products="$PWD/build/macos/Build/Products/Debug"
plugin="$products/flutter_midi_command_darwin.o"
if [[ ! -f "$plugin" ]]; then
  echo "Run flutter build macos --debug first." >&2
  exit 1
fi
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
contents="$temp/MidiCheck.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MidiCheck</string>
<key>CFBundleName</key><string>MidiCheck</string>
<key>CFBundleIdentifier</key><string>org.openhkamp.openmeister40.midicheck</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$products" \
  tool/coremidi/main.swift "$plugin" -o "$contents/MacOS/MidiCheck"
flutter build bundle --no-pub --debug --target-platform darwin \
  --target tool/coremidi/main.dart --asset-dir "$contents/Resources/flutter_assets" \
  --depfile "$temp/assets.d"
"$contents/MacOS/MidiCheck"
