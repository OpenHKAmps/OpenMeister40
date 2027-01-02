# Changelog

## Unreleased

These changes apply to the desktop and web editors built from source.

- [Store and Restore](docs/device-controls.md#store-or-restore) now save the source Power Soak level even when it differs from the AMP slot. The wired confirmation lists each affected slot and its old and new levels.
- [Compare a single AMP preset](docs/editor.md#compare-presets) without losing edits, even when the current slot is unknown. Hold Compare to check all 128 slots.
- [Compare Memories](docs/device-controls.md#compare-memories) shows increases, decreases and switch states side by side. Filter by change and control group, or turn on **Show exact values** for level settings.
- Review [GM36 imports](docs/libraries.md#grandmeister-36-import) with the original and converted Power Soak levels side by side.
- Fixed gray panels hiding expanded comparison values. Search by bank and letter, then select and copy the values.
- [Read all 128 factory tones](docs/libraries.md#read-factory-presets) into a protected reference on a verified wired Deluxe 40.
- Ignore validated FSM preset echoes without interrupting MIDI monitoring. Physical FSM-432 testing is pending.
- Show when an amp menu, test mode or power failure blocks Live edits.
- [PRESET and A–D](docs/editor.md#browse-banks-and-presets) now recall directly in AMP after checks, even with Live off. BANK stages a selection. Choose **Preview** from the preset list to browse locally.
- Apply routine controls and Power Soak selections directly. [Confirm AMP overwrites once](docs/editor.md#when-the-editor-asks-for-confirmation). Undo individual preset changes in Manage presets.
- Find factory presets and reset instructions separately in the offline guide.

## 1.0.0-beta.4

- First [desktop downloads](https://github.com/OpenHKAmps/OpenMeister40/releases/tag/v1.0.0-beta.4) for macOS and Linux. The macOS ZIP is universal, ad hoc signed and not notarized. Linux packages include AppImage and Debian builds for x86-64 and ARM64. The [tagged source](https://github.com/OpenHKAmps/OpenMeister40/tree/v1.0.0-beta.4) includes the packaging tools.
- The background MIDI check runs every five seconds without flashing a busy indicator or interrupting controls. Foreground reads show progress while keeping the panel at its normal size.

See [installation](README.md#install) and [package checks](docs/verification.md#desktop-package-checks).

## 1.0.0-beta.3

This beta includes source code and the [web editor](https://openhkamps.github.io/OpenMeister40/). Settings and the license page show the same [public version](docs/versioning.md).

### Editor and MIDI

- Adjust all 11 level and EQ dials and Delay Time in 256 steps. Modulation Rate has 64 positions. Changing the modulation type preserves the rate. Double-tap a dial or press Home to return to its minimum.
- Stage a bank with the arrows, then choose A–D. Bank and preset numbers wrap at both ends. Compare locks the displayed tone while you inspect it.
- See a local name on AMP when the stored controls match. Factory matches that differ only in Volume have a separate label.
- Enable Modulation, Delay and Reverb when their levels move above zero. Store bypassed effects at zero so they stay off on recall. Simulated Audition follows the APP effect switches and preserves power, mute and global EQ.
- Discard queued Live edits after a route interruption. A fresh read is required when the last edit is uncertain. Review amplifier routing, EQ and power defaults separately from APP settings.
- Choose **Info → Feedback** to open a new GitHub issue.

### Libraries and files

- Select several memories to export together or review for recoverable deletion. Edit names and credits in Manage. Confirm before replacing an occupied preset.
- Import a GrandMeister 36 library as a separate Deluxe 40 copy after reviewing power positions. Repeated imports get numbered titles.
- Start new APP slots with effects off, Delay Time at 51 ms and the amp dials at 50%. Preserve unnamed slots, native control values and unsaved edits when managing libraries.
- Export protected SysEx reports in a browser without changing the original bytes. Use the official GM40 document type and MIME type. The catalogue identifies 90 matching factory records.
- Refresh embedded Flutter frameworks during incremental macOS builds.

See [verification](docs/verification.md#official-app-comparison-december-31-2026) for the wired and browser checks. The updated full Audition sequence and official iPad file round trip remain unverified.

## 1.0.0-beta.2

### Added

- Landscape and compact controls, keyboard navigation, searchable help and a simulated amplifier.
- Offline libraries, preset comparison, artist bank downloads, memory import and export, and backup comparison. Official iPad re-import remains unverified.
- MIDI monitoring, a read-only macOS probe and offline analysis. Eligible wired MIDI sessions on all platforms support guarded Live controls and protected differential Store. See the [command checklist](docs/commands.md).

### Changed

- The connection bar and MIDI settings count down five seconds before each of three automatic retries. If the connection stays down, select **Retry** to try again.
- The web editor explains startup failures, keeps offline editing available without Web MIDI and offers a retry when access is blocked. Each connection attempt requests MIDI permission at most once.
- The web editor keeps its desktop layout when resized. Scroll or zoom in a smaller window. Scrolling over a knob while the page is clipped leaves the setting unchanged.
- The desktop application ID is now `org.openhkamp.openmeister40`. [Import earlier libraries](docs/desktop.md#bringing-over-an-earlier-library) without changing the original files. Browser database names are unchanged.
- macOS and Linux keep one running instance and forward incoming documents to it.
- The license screen includes storage adapter and capture fixture notices.

### Verified

- One wired Deluxe 40 on firmware 1.16 passed a [full 128-preset restore](docs/verification.md#full-bank-restore). The macOS debug app and local Chrome also passed a [Live editing check](docs/verification.md#wired-live-checks-in-macos-and-chrome).
- A [wired check on 24B](docs/verification.md#post-review-wired-check) confirmed reconnect, mute, Revert and same-slot recall without writing presets.

### Fixed

- Store follows the displayed slot. A late save or a library rename preserves newer APP edits. Exporting a single preset uses the selected saved slot.
- Mute follows the requested state even when the display is stale. Revert keeps unsent Monitor edits out of Live and preserves fine modulation speed.
- Damaged records no longer hide intact libraries or recovery history. Web startup offers Retry after an interrupted load.
- macOS waits for queued imports during normal shutdown. The Linux launcher reports an unconfirmed handoff.
- Revert keeps the latest physical knob reading from before the first edit to that control. Saving an APP preset preserves native EQ precision.
- Live stops on a confirmed receive-channel mismatch. Matching background replies keep a settings review open. Changed settings or a different connection require a new review.
- A stale preferences window cannot overwrite a newer record. Windows keeps the same library and transfer directory throughout a session.
- After an external preset change, a verified wired connection now refreshes the live tone instead of showing the preset’s stored EQ and Power Soak. Unsent local drafts are preserved.
- **Keep EQ across presets** now preserves the exact Resonance and Presence values in APP mode and Simulator, including changes smaller than a MIDI controller step.
- Corrected stale effect indicators and highlighted changes smaller than one MIDI CC step. The editor shows the amp-reported bank and preset (for example **AMP 24B**) and lights the matching A–D indicator. This display cannot select a Store destination.
- Fixed a Linux rendering race on shutdown and allowed queued document imports to finish during normal close.
