# [OpenMeister40](https://github.com/OpenHKAmps/OpenMeister40)

OpenMeister is a free, open-source editor for the Hughes & Kettner GrandMeister Deluxe 40. Edit tones, organize 128-slot libraries and practice with a simulated amp. No account or official app is required.

**[Open the web editor](https://openhkamps.github.io/OpenMeister40/)** · **[Install the desktop app](#install)** · [Run from source](#run-from-source) · [User guides](docs/README.md) · [When the editor asks for confirmation](docs/editor.md#when-the-editor-asks-for-confirmation) · [Contribute](CONTRIBUTING.md) · [Agent instructions](AGENTS.md)

Use desktop Chrome for MIDI. [Browser messages](docs/midi.md#browser-messages) explain how to resolve startup and permission problems. The web editor keeps its desktop layout at every window size. Scroll or use browser zoom to reach the entire panel. Libraries and preferences stay in that browser profile. Export your libraries before clearing site data.

## Install

Desktop beta [1.0.0-beta.4](https://github.com/OpenHKAmps/OpenMeister40/releases/tag/v1.0.0-beta.4) runs without Flutter. Choose [macOS](#macos) or [Linux](#linux).

### macOS

[Download the universal ZIP](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/OpenMeister40-1.0.0-beta.4-macOS-universal.zip) for macOS 12 or later (Apple silicon or Intel). Unzip it and drag **OpenMeister.app** to Applications. Alternatively, install from our [Homebrew tap](https://github.com/OpenHKAmps/homebrew-tap).

```sh
brew install --cask openhkamps/tap/openmeister40
```

The beta is ad hoc signed and Apple has not notarized it. If macOS blocks the first launch, verify the download and follow [Apple’s guidance](https://support.apple.com/en-us/102445) only if you trust the app. Homebrew uses the same ZIP.

### Linux

On **Ubuntu 24.04 or Debian 13**, run this command as your regular user, without `sudo`.

```sh
curl -fsSL https://openhkamps.github.io/OpenMeister40/install.sh | sh
```

The [installer](web/install.sh) selects the x86-64 or ARM64 AppImage, verifies the downloads with SHA-256 and adds **OpenMeister** to your applications menu. You can also run `~/.local/bin/openmeister40`. To update, quit the app and rerun the command.

[Requirements and removal](docs/linux.md#desktop-downloads) · [Manual installation](#manual-installation)

#### Manual installation

| System | Download |
| --- | --- |
| Linux, Intel or AMD 64-bit | [Debian / Ubuntu](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/OpenMeister40-1.0.0-beta.4-Linux-amd64.deb) · [AppImage](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/OpenMeister40-1.0.0-beta.4-Linux-x86_64.AppImage) |
| Linux, ARM64 | [Debian / Ubuntu](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/OpenMeister40-1.0.0-beta.4-Linux-arm64.deb) · [AppImage](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/OpenMeister40-1.0.0-beta.4-Linux-arm64.AppImage) |

[Verify the download](docs/desktop.md#download-checks-and-updates) against [SHA256SUMS](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/SHA256SUMS). Run `uname -m` to check your processor. Choose Intel or AMD for `x86_64` and ARM64 for `aarch64`. From the download folder on **Ubuntu 24.04 or Debian 13**, install the matching package.

```sh
sudo apt install "./OpenMeister40-1.0.0-beta.4-Linux-$(dpkg --print-architecture).deb"
```

For the **AppImage**, make the file executable and open it. Replace `x86_64` with `arm64` on ARM.

```sh
chmod +x OpenMeister40-1.0.0-beta.4-Linux-x86_64.AppImage
./OpenMeister40-1.0.0-beta.4-Linux-x86_64.AppImage
```

See [Linux requirements and troubleshooting](docs/linux.md#desktop-downloads) for graphics, MIDI and FUSE. [Verify a download or update the app](docs/desktop.md#download-checks-and-updates). Windows, iOS/iPadOS and Android downloads are planned. This beta has no installer for those platforms.

## Run from source

Install Git, [Flutter](https://docs.flutter.dev/get-started/install) 3.50.4 with its bundled Dart 3.14.4 and the tools for your target below. From the OpenMeister40 repository root, check your setup and install the locked dependencies. The first run needs network access.

```sh
flutter doctor -v
flutter pub get --enforce-lockfile
```

Choose the command for your target. Run desktop commands on the corresponding operating system.

| Target | Install first | Run from the repository root |
| --- | --- | --- |
| macOS | Xcode and its command-line tools | `flutter run -d macos` |
| Linux | [GTK, ALSA and build tools](docs/linux.md#build-and-run-the-deluxe-40-editor) | `flutter run -d linux` |
| [Windows](docs/windows-smoke.md#run-on-windows) | [Visual Studio with Desktop development with C++](https://docs.flutter.dev/platform-integration/windows/setup), CMake tools and the Windows SDK | `flutter run -d windows` |
| Web | Chrome | `flutter run -d chrome` |

macOS and Linux have passed [desktop checks](docs/verification.md#review-regressions). Windows is experimental. [Native Windows build and launch](docs/windows-smoke.md#native-validation) still need verification.

For Android or iOS development, configure the platform SDK, start a simulator or connect a development device, then use `flutter devices` and `flutter run -d DEVICE_ID`. Replace `DEVICE_ID` with the listed ID. Building for iOS requires macOS and Xcode.

## Try it without an amp

**APP** means the library on this device. **AMP** means the connected amplifier or simulator. Offline editing and simulation produce no audio.

1. Select **APP** and click either red display to choose a preset.
2. Drag a knob to change the tone. Use **Compare** to see what changed.
3. In an editable APP library, hold **Store** for three seconds to save the current slot. **Switching slots discards unsaved tone edits.**
4. To practice backups, open **Global Settings → Midi channel → MIDI connection**. On compact screens, choose **MIDI connection** directly. Type `simsim` and press Enter outside a text field to reveal **Simulator**. Selecting it disconnects physical MIDI.

[Manage presets](docs/preset-manager.md) · [Import earlier libraries](docs/desktop.md#bringing-over-an-earlier-library) · [Import a GM36 library](docs/libraries.md#grandmeister-36-import) · [Get artist banks](docs/libraries.md#optional-reference-memories)

![OpenMeister editor displaying a synthetic preset](test/goldens/editor_landscape.png)

## Connect an amplifier

Start with the [MIDI setup guide](docs/midi.md). Connecting can send read requests. See [read-only browsing](docs/device-controls.md#read-only-session) before trying the controls. Live edits can change volume. Keep a verified backup before making changes.

- The shared editor offers 21 Live controls on a confirmed Deluxe 40 using a single eligible two-way MIDI interface. [Global Mute](docs/device-controls.md#sound-and-settings) works with Live off. [Wired Live tests](docs/verification.md#wired-live-checks-in-macos-and-chrome) passed in the macOS debug app and local Chrome on one Mac. Physical Linux and Windows MIDI remain unverified.
- Choose **Connect amp** above the editor on any platform. In Chrome, allow MIDI and SysEx access. Look for **Deluxe 40 connected** and the firmware version.
- Split ports and recognized wireless links remain read-only. Browsers may label virtual or wireless ports as serial. Check the physical connection.
- **FSM-432 foot controller** (optional). OpenMeister follows incoming MIDI preset changes. We tested [simulated footswitch messages](docs/research.md#program-change-and-the-footswitch). We haven’t tested a physical FSM-432 or expression pedal.
- **[PRESET and A–D](docs/editor.md#browse-banks-and-presets) can change the amp even with Live off.** BANK stages a selection. Tap the top red display and choose **Preview** to browse locally.
- [Recall and Power Soak](docs/device-controls.md#recall-and-power-soak) require a verified wired amp, current status and both Store and MIDI Learn off. Recall and nonzero wattage also require a positive speaker-jack signal and a suitable connected cabinet. Check the cabinet yourself. The signal alone cannot verify a load.
- [Global EQ](docs/device-controls.md#sound-and-settings), Global Power Soak and Live audition act immediately.
- [Store and Restore](docs/device-controls.md#store-or-restore) save the source Power Soak level. On a wired amp, review all changes to stored levels in one confirmation. Reserved bits must still match.

One wired Deluxe 40 passed a [full 128-preset restore](docs/verification.md#full-bank-restore) with unchanged Power Soak levels. Two final reads matched the original bank byte for byte. Recovery after an interruption remains unverified. The [official iPad app re-imported a test library on macOS](docs/verification.md#official-app-re-import-on-mac). Testing on an iPad is still pending.

## Project

[Changelog](CHANGELOG.md) · [Versioning](docs/versioning.md) · [Feature status](docs/parity.md) · [Open work](docs/backlog.md) · [Report a bug](CONTRIBUTING.md#report-a-problem) · [Security](SECURITY.md)

OpenMeister is independent of Hughes & Kettner. Product names identify compatible equipment. The [MIT license](LICENSE) covers the project. Retain the [storage attribution](lib/storage/LICENSE), [fixture notice](docs/capture-notice.txt) and applicable [third-party notices](CONTRIBUTING.md#licenses-and-distribution).
