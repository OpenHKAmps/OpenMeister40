# Desktop use and local checks

OpenMeister40 builds the OpenMeister editor for the Deluxe 40. The current application ID is `org.openhkamp.openmeister40`. The [verification record](verification.md) distinguishes local builds, simulations, recorded hardware measurements and outstanding work.

## Download checks and updates

On Linux, the [one-line installer](linux.md#desktop-downloads) verifies its downloads. Quit the editor and rerun the same command to update, or follow the [removal instructions](linux.md#update-or-remove).

For [manual downloads](../README.md#install), get [SHA256SUMS](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.4/SHA256SUMS) from the same [release](https://github.com/OpenHKAmps/OpenMeister40/releases/tag/v1.0.0-beta.4) as your file. Open a terminal in the download folder.

- **macOS** — Run `shasum -a 256 OpenMeister40-1.0.0-beta.4-macOS-universal.zip` and compare all 64 characters with the line for the ZIP. Homebrew also checks its pinned SHA-256.
- **Linux** — Run `sha256sum --ignore-missing --check SHA256SUMS`. Check that the exact file you plan to use appears with `OK`.

A mismatch means you should discard the download. The checksum checks the file against the release manifest. It does not identify the publisher or establish that Apple has approved the app.

Quit the editor before updating. Homebrew users can run `brew update` then `brew upgrade --cask openhkamps/tap/openmeister40`. For direct downloads, replace the app in Applications or the AppImage, or install the newer Debian package with `sudo apt install ./FILENAME.deb`. Use one install method at a time. To remove a Homebrew installation, run `brew uninstall --cask openhkamps/tap/openmeister40`. For a Debian installation, use `sudo apt remove openmeister40`. For a ZIP or standalone AppImage, remove the application file. Keep the library data directory if you want to reuse your presets.

## Bringing over an earlier library

On macOS and Linux the new application ID gives this editor its own data directory. Use the following steps to import an earlier library. The dialog shows the previous application ID.

1. Finish or resolve any interrupted hardware transfer in the earlier app. Close that app before importing. The new editor cannot recover a journal left in the old profile.
2. In the new editor choose **Library** and press the folder icon beside **Import**. Its tooltip is **Import earlier libraries**.
3. Choose the old `memories` directory containing `.gh` files. Select only a trusted folder. The dialog includes a selectable path.
4. Check the summary, then open the imported library from the list. Leave the old installation and original files in place until you verify the result.

| System | Typical old catalog |
| --- | --- |
| macOS | `~/Library/Containers/org.glasshead.glasshead/Data/Library/Application Support/org.glasshead.glasshead/memories` |
| Linux | `~/.local/share/org.glasshead.glasshead/memories` |

Use **Shift-Command-G** in the macOS picker or **Ctrl-L** on Linux. On Linux a custom `XDG_DATA_HOME` replaces `~/.local/share`. Some earlier builds used the executable name `glasshead` for the application directory. If a folder is inaccessible, use the earlier editor's individual library exports and import those in the new editor.

The [importer](../lib/storage/legacy_import.dart) appends validated libraries in saved order where possible. It preserves stored protection and raw bank data, skips identical content and ignores deleted records. The original folder, current selection and active tone are left alone. No MIDI requests are issued. An interrupted import may have added some libraries. It is safe to retry with the same unchanged folder.

Only ordinary files directly inside the selected folder are eligible. The limits are 4,096 matching files, 5 MiB per record and 64 MiB of input. Damaged, incompatible and oversized records can appear as skipped. Stop any process changing the old directory before importing. Transfer journals, unsaved edits and old hardware authorizations are excluded.

On Windows the [storage adapter](../lib/storage/storage_native.dart) chooses one data directory per session. It looks for library or transfer records in the current profile first, then in the two legacy profiles. If all are empty, it reuses the first existing legacy directory or starts in the current one. It never combines profiles. This selection has synthetic tests only.

## One instance per product

The three OpenHKAmp products have separate process ownership. Each editor can coexist with the others. An installation with an old ID is a different product to the operating system. Do not connect old and new builds to the same physical interface concurrently.

On macOS the [runner](../macos/Runner/MacInstance.swift) acquires a per-user file lock before starting Flutter. A forced second launch can activate the owner and pass local memory files to it. The kernel releases the lock on exit. An empty lock file may remain. On Linux the [launcher](../linux/runner/main.cc) forwards activation or file paths over a same-user Unix socket. See [Linux checks](linux.md), [document handling](documents.md) and the [hardware policy](commands.md).

## Checking macOS locally

Use an idle test account and trusted builds. The first Swift test uses isolated temporary directories. The separate window test opens the local profile and closes only test processes. The file test uses a randomly named test sandbox and a synthetic bank. It modifies the temporary copy's bundle identifier and ad hoc signature for isolation.

```sh
work=$(mktemp -d)
swiftc macos/Runner/MacInstance.swift tool/test_macos_instance.swift -o "$work/locks"
"$work/locks"
flutter pub get --enforce-lockfile
flutter build macos --release --no-pub
app=build/macos/Build/Products/Release/OpenMeister.app
python3 -B tool/check_macos.py "$app"
swiftc tool/macos_launch_test.swift -o "$work/launch"
"$work/launch" "$(uname -m)" "$app"
python3 -B tool/macos_document_test.py "$app"
```

The launch test accepts more local OpenHKAmp app paths after the first. It requires a normal exit with status zero. Forced termination is for cleanup only. See [document handling](documents.md#apple-hosts) for how pending imports affect Quit. Run `x86_64` under Rosetta only when already available. That test does not establish behavior on a physical Intel Mac.

## Distribution remains separate

Our downloadable beta uses an ad hoc signature without the hardened runtime. Apple has not notarized it. A hardened app with unsigned-team Flutter frameworks failed before opening its first window even though a strict seal check passed. The package check rejects that combination and debugger entitlements. Keep hardened runtime, a matching Developer ID team on all nested code, timestamped signatures, a notarized build, verification of the stapled ticket and a clean-machine launch as separate requirements for a Developer ID release. See [Apple's notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [common signing problems](https://developer.apple.com/documentation/security/resolving-common-notarization-issues).

`python3 -B tool/check_macos.py --distribution "$app"` requires a [clean tagged checkout](versioning.md#checks-for-a-future-release) and checks signatures locally. It cannot establish notarization, official compatibility or readiness to publish. The [Linux package notes](linux.md#debian-packaging-tests) describe development tests. No upload, signing service, public release or publication is part of these checks.
