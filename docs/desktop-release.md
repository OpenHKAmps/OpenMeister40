# Desktop beta builds

For installation, see the [downloads](../README.md#install). For test scope, see the [package checks](verification.md#desktop-package-checks). This guide is for maintainers. Building never publishes an app.

## Start with the tagged app

Use a fresh checkout of this repository at the approved [version tag](versioning.md) outside your home directory. On macOS use a path under `/private/tmp` to avoid embedding personal paths. Use Bash, Python 3.10 or newer and Flutter 3.50.4. Set `FLUTTER_ROOT` to its absolute SDK directory with `bin` on PATH. Run on each build host.

```sh
set -eu
python3 -B tool/release_check.py
python3 -B tool/check_product.py
flutter pub get --enforce-lockfile
version=$(python3 -B tool/app_version.py)
out=$(mktemp -d)
export SOURCE_DATE_EPOCH=$(git show -s --format=%ct HEAD)
tools="$PWD/tool"
```

The first public desktop tag, `v1.0.0-beta.4`, includes the packaging tools. Build with the tools from the same tag as the app. Keep the earlier `v1.0.0-beta.3` tag unchanged.

## Universal macOS ZIP

On a Mac with Xcode, start from the tagged app checkout.

```sh
flutter build macos --release --no-pub
app="build/macos/Build/Products/Release/OpenMeister.app"
bash "$tools/package_macos_beta.sh" "$app" "$out/OpenMeister40-$version-macOS-universal.zip"
```

The beta packager checks the tag and both architectures, strips debug paths from the staged executable, adds font notices, applies an ad hoc signature and verifies the extracted app. Use a dedicated macOS desktop session for launch tests. A temporary app ID isolates stored data, but the tests still open and focus windows. Test both architectures with a synthetic library. Disclose the lack of notarization in the download notes. Developer ID releases have a separate, stricter signature check in `tool/check_macos.py --distribution` and require notarization and Gatekeeper testing.

## Linux packages

Build once per architecture on Ubuntu 24.04 with the [Linux tools](linux.md), `liblzma-dev`, `dpkg-dev`, `binutils`, `xz-utils`, `curl` and `squashfs-tools`. Use a native or emulated system matching the target. For the first build, set `SOURCE_KIT` and `APPIMAGE_RUNTIME` to the absolute paths of the pinned source archive and the matching raw launcher. For a rebuild after publication, leave both unset to recover those inputs from the first public desktop release. The packager verifies the launcher's digest and architecture before assembly.

```sh
arch=$(dpkg --print-architecture)
case "$arch" in
  amd64) target=x64; label=x86_64; size=944632 ;;
  arm64) target=arm64; label=arm64; size=936456 ;;
  *) exit 1 ;;
esac
flutter build linux --release --no-pub
bundle="$PWD/build/linux/$target/release/bundle"
python3 -B tool/release_check.py linux "$bundle"
export MATERIAL_NOTICES=$(mktemp -d)
base=https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4
kit=AppImage-runtime-fedfad5-source
rev=fedfad51acc2860b2916a1eef32ba4a500ff31ef
(
  cd "$MATERIAL_NOTICES"
  if [[ -n "${SOURCE_KIT:-}" ]]; then
    cp "$SOURCE_KIT" "$kit.tar.gz"
  else
    curl -fLsS "$base/$kit.tar.gz" -o "$kit.tar.gz"
  fi
  echo "9934812fc7e09aceb0f2cb81bd54c5e1cf55d49b47eff0d1996f91cb02b1fc17  $kit.tar.gz" | sha256sum -c -
  tar -xzf "$kit.tar.gz"
  (cd "$kit" && sha256sum -c SHA256SUMS)
  cp "$kit/APPIMAGE-NOTICES.txt" .
  tar -xOf "$kit/sources/type2-runtime-$rev.tar.gz" "type2-runtime-$rev/LICENSE" > LICENSE
  if [[ -n "${APPIMAGE_RUNTIME:-}" ]]; then
    cp "$APPIMAGE_RUNTIME" runtime
  else
    curl -fLsS "$base/OpenMeister40-1.0.0-beta.4-Linux-$label.AppImage" -o reference
    head -c "$size" reference > runtime
  fi
  cp "$FLUTTER_ROOT/bin/cache/artifacts/material_fonts/MaterialIcons_LICENSE.txt" .
)
cp "$tools/MaterialIcons_NOTICE.txt" "$MATERIAL_NOTICES/"
bash "$tools/package_linux_deb.sh" --distribution "$bundle" "$out"
bash "$tools/test_linux_deb.sh" "$bundle" "$out"/*.deb
mv "$out"/*.deb "$out/OpenMeister40-$version-Linux-$arch.deb"
python3 -B "$tools/package_linux_appimage.py" "$bundle" "$out" \
  --runtime "$MATERIAL_NOTICES/runtime" --distribution
cp "$MATERIAL_NOTICES/$kit.tar.gz" "$out/"
```

Repackage the same bundle into a fresh directory and compare bytes. On Ubuntu 24.04 and Debian 13, test installation and removal, AppImage launch, opening synthetic files and forwarding to an existing window. Use an isolated account with MIDI disconnected. Record any emulation, extraction or desktop limitations.

## Publish only after approval

1. Collect one ZIP, two AppImages, two Debian packages and one source kit in a clean directory. Run `LC_ALL=C shasum -a 256 *.tar.gz *.deb *.AppImage *.zip > SHA256SUMS` followed by `shasum -a 256 -c SHA256SUMS`. Inspect all seven filenames and ensure no profiles, research captures, local paths or keys are included.
2. Create a draft GitHub prerelease on the **existing** tag. Include installation links, hardware limits, signing status and the notice below. Check every uploaded size and SHA-256 against local files, then publish the prerelease and verify public downloads. Never replace a published file in place.
3. Update this repository's install links, changelog and verification record. Follow the [tap guide](https://github.com/OpenHKAmps/homebrew-tap#updating-a-cask) for the ZIP. Web deployment is independent.

### Linux installer

After both AppImages are public, update `version`, `x86_sha` and `arm_sha` in [web/install.sh](../web/install.sh) from the verified release. Set `icon_sha` from `linux/desktop/org.openhkamp.openmeister40.png` at that tag. Keep the previous pins until all three downloads are available.

1. Run `shellcheck web/install.sh` and `python3 -B tool/test_linux_installer.py` on Linux. Test install, launch, update and removal as an ordinary user on each supported architecture.
2. After publication approval, copy `web/install.sh` to `install.sh` at the root of `gh-pages`. A script-only update leaves the web editor unchanged.
3. After deployment, run `curl -fsSL https://openhkamps.github.io/OpenMeister40/install.sh | cmp web/install.sh -`. Test the [public commands](linux.md#desktop-downloads) in a clean account and update the README and release notes.

### AppImage notice

The Type 2 runtime includes a statically linked, modified libfuse 3.15.0 (© 2001–2007 Miklos Szeredi and contributors) under LGPL 2.1. You may modify the launcher for your own use and reverse engineer it to debug those modifications. Keep `AppImage-runtime-fedfad5-source.tar.gz` alongside both AppImages. It contains sources, notices and relinking instructions. The original Alpine build did not pin every package revision, so identical rebuilt launcher bytes are not guaranteed. Review licenses, sources and pins together when updating the runtime.
