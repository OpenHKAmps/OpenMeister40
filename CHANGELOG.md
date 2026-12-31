# Changelog

## Unreleased

The development target is **1.0.0-beta.1**. This beta focuses on stability. Settings and the license page show the same [public version](docs/versioning.md).

OpenMeister40 is the standalone GrandMeister Deluxe 40 editor. The desktop app is named **OpenMeister**. See [verification](docs/verification.md) for the tested platforms and [parity](docs/parity.md) for remaining gaps.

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
