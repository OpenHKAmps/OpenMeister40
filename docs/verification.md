# Verification record

[Local checks](../CONTRIBUTING.md#local-checks) use synthetic data. [Replay tools](README.md#diagnostics-and-private-evidence) require private inputs. The [parity matrix](parity.md) tracks functionality and the [command checklist](commands.md) records physical limits.

Short commit IDs identify historical test builds. Some are no longer in the local Git history after consolidation.

## Compare checks

The full Flutter suite passed. [Session tests](../test/wired_session_test.dart) and [editor tests](../test/device_dialogs_test.dart) used synthetic MIDI to check cached and single-slot reads, the comparison picker, edit retention and rejection of late replies. A reference alone left the current slot unconfirmed.

The [compiled Chrome test](../tool/check_web_poll.cjs) used synthetic MIDI. A tap read slot 1 once. A three-second hold opened **Compare Memories** with a full bank. The test checked both Gain columns for visible text and exact values on first expansion. Hiding and restoring exact values, expanding or collapsing all rows and combining filters caused no further bank reads, writes or recalls.

[Comparison tests](../test/comparison_fields_test.dart) check direction at native precision, including levels that round to the same percentage. They distinguish switch states from numeric changes. [Widget tests](../test/bank_comparison_test.dart) cover arrows, On/Off badges, search, column alignment while scrolling and 320-pixel layouts with doubled text. These workflows have not been tested with a physical amp.

## GM36 import review

The [picker tests](../test/gm36_memory_import_test.dart) check both wattage rows, screen reader labels and access to both actions at 360 × 480. In Chrome, **Cancel** left the library list unchanged. **Import copy** added a synthetic GM36 bank as a Deluxe 40 library that remained available after reload. Neither action requested MIDI access.

## Official app re-import on Mac

On January 1, 2027, GM40Remote 1.1.1 (build 25022702), the official iPad app running on macOS, opened a synthetic `.gm40memory` file through Launch Services with USB MIDI disconnected. The production codecs generated a GM36 bank, converted it to GM40 and converted that copy back to GM36. Each official app received its own format.

The official app saved a new archive in Documents. Its bytes differed, but resolving the keyed archive references and comparing typed values showed **zero differences** across all 128 slots and library fields. The fixture included named presets, author credits, four channels, all five Power Soak positions, a writable bank and active slot 47. OpenMeister40 decoded the saved file and matched the source tones and metadata.

In headless Chrome, OpenMeister40 also imported the official GM36Remote save through **Library → Import**. The converted library remained available after reloading.

### Official edit and Share export

With MIDI disconnected, the same official app edited the synthetic bank in APP mode. Slot 2 gained Boost. All other presets were unchanged. **Library → Share → Save** produced a file identical byte for byte to the edited archive in Documents.

OpenMeister40 imported this export in headless Chrome and retained the bank after reload. Its production codec independently decoded the Share file and re-encoded it. All typed fields, including the active slot, names, author credits and 128 preset records, matched after resolving object references.

This checks one writable bank on macOS. Exchange on a physical iPad, protected libraries and amplifier behavior remain separate checks. The private evidence folder `reimport-20270101` contains the inputs, official saves, Share exports, comparisons and hashes.

## Factory bank and native controls

The [Chrome test](../tool/check_web_poll.cjs) used a simulated MIDI port in the compiled web editor. It read the factory bank twice and verified that the second read detected the duplicate.

On January 1, 2027 a headless CoreMIDI probe identified one wired Deluxe 40 running firmware 1.16. These tests used the physical amp. The editor UI and disconnect cases used synthetic peers. No factory or user presets are included in this repository.

| Check | Observed result |
| --- | --- |
| Factory read | Two separate factory requests returned the same 4,096 payload bytes. The 4,108-byte replies passed framing and checksum checks. The production codec decoded and re-encoded all 128 records exactly with their original bytes as bases. Seventy slots equaled the user bank on this unit. The user bank, panel and configuration matched before and after. |
| MIDI Learn | Native field 80 at 127 then 0 echoed both values. Configuration byte 2 went from hex 24 to 25 to 24. The panel and user bank stayed identical. No Program Change was sent during Learn. |
| Native Store | Field 16 at 127 stored the current 32-byte tone in slot 1 (1A) on both trials. Only that slot changed. The second trial also recorded an addressed report and a field 16 notification with value 0. The original addressed record was restored after each trial, acknowledged, read individually and checked against two identical full-bank reads. |
| Footswitch | Sending only the companion for 24B (member 05, field 90, value 93) left the 1A panel and settings unchanged. This does not test an FSM-432. |
| Delay precision | CC4/CC36 pairs 55/0, 55/64, 56/63, 56/127, 56/0 and 57/64 produced native codes 110, 111, 112, 113, 112 and 115. Only delay data and checksum changed in panel replies. |
| Modified flag | Restoring native delay code 33 reproduced the original panel. Status byte 3 still read hex 03 instead of 01. The second native Store cleared bit 1. After addressed recovery the original user bank, panel and settings all matched. |

[Guide tests](../test/guide_test.dart) cover factory reads, restricted amp states and separate results for reset and preset searches. [Session tests](../test/session_test.dart) also check the six measured delay pairs and synthetic FSM echoes across 128 slots.

[Session tests](../test/wired_session_test.dart) cover factory reads without activating the reference, replacing the user bank or changing the comparison baseline. [Status tests](../test/device_dialogs_test.dart) inject menu, test and power failure flags. These four conditions have no physical confirmation.

## Current confirmation workflow

[Compiled Chrome checks](../tool/check_web_poll.cjs) start at a simulated 1B. PRESET UP recalls 1C, BANK UP stages 2C without sending a Program Change, and D recalls 2D. The tests verify the two program numbers, the indicated letter and the absence of a recall prompt. These gestures have not been tested on a physical amp.

See [when the editor asks for confirmation](editor.md#when-the-editor-asks-for-confirmation) for the triggers and choices.

The [browser test](../tool/test_web_instance.cjs) imports a synthetic reference through the catalogue and checks for a source notice without a confirmation dialog. The [simulator test](../test/device_dialogs_test.dart) restores one slot and a full bank directly. Copying a stored tone into APP still requires confirmation.

[Simulated wired tests](../test/device_dialogs_test.dart) cover direct Power Soak, Speaker Off and Global Power Soak actions, the preset list’s Preview and Recall choices, cancellation, stale connections and protected backups. For Store and Restore they check that one confirmation shows each affected slot and both Power Soak levels. They also check that reserved-bit changes block the whole transfer. [Manage tests](../test/library_view_test.dart) cover direct draft edits and Undo, including recovery of a displaced final slot. They also check that Save on exit commits the reviewed changes once and keeps failed edits available for retry. The revised controls have not been tested on a physical amplifier.

The [browser test](../tool/check_web_poll.cjs) uses synthetic Web MIDI to store an APP preset in 1B with a change from 5 W to Speaker Off. Cancel writes nothing. Store writes only 1B and verifies all 128 presets without sending a live Power Soak or Program Change command. The [review layout tests](../test/transfer_review_test.dart) cover all 128 changed levels in one scrollable dialog with the actions visible.

On January 1, 2027, static analysis and all 877 host tests passed on macOS, including the updated Compare and preset controls. Release builds compiled for universal macOS, Linux ARM64 and web. The macOS signature check passed. Headless Chrome exercised the compiled editor with synthetic MIDI. The earlier Linux ARM64 run of 69 focused tests predates the direct power controls. The results below describe earlier builds.

## Desktop package checks

### 1.0.0-beta.5

All seven [release downloads](https://github.com/OpenHKAmps/OpenMeister40/releases/tag/v1.0.0-beta.5) matched their local sizes and SHA-256 checksums. These release checks did not use a physical amp.

- The macOS ZIP passed extraction and ad hoc signature checks for Intel and Apple silicon. Apple has not notarized it. A fresh Homebrew tap installed the published ZIP and removed the app in an isolated directory.
- AppImages and Debian packages built twice with identical bytes. On Ubuntu 24.04 and Debian 13, both formats passed launch, file import, single-instance and close checks. The tests used ARM64, emulated x86-64 and AppImage extraction. The headless desktops lacked the accessibility bus.
- The [Linux installer](linux.md#desktop-downloads) passed upgrade, launch, reinstall and removal checks with downloaded release assets. The synthetic library and settings marker stayed intact. On x86-64 the installed AppImage ran under QEMU. The published installer matched the tested script.
- The [web editor](https://openhkamps.github.io/OpenMeister40/) matched the tagged JavaScript. Chrome showed the expected version on startup and reload. With simulated MIDI, Compare Memories showed exact values on first expansion.

### First desktop beta

[Beta 1.0.0-beta.4](https://github.com/OpenHKAmps/OpenMeister40/releases/tag/v1.0.0-beta.4) is the first desktop download. All seven public downloads matched their local sizes and SHA-256 hashes. See [installation](../README.md#install) and [packaging](desktop-release.md).

- **macOS** — The [Homebrew cask](https://github.com/OpenHKAmps/homebrew-tap/blob/main/Casks/openmeister40.rb) installed the same universal ZIP and uninstalled cleanly in a disposable directory. Both architectures passed signature checks. Test copies opened synthetic files, rejected duplicate launches and ran alongside the other editor on Apple silicon and under Rosetta. The app is ad hoc signed. Apple notarization, Gatekeeper on first download and a physical Intel Mac remain unverified.
- **Linux** — Both formats on ARM64 and emulated x86-64 passed launch, file import, single-instance and exit checks on Ubuntu 24.04 and Debian 13. The Debian packages also passed installation and removal. AppImages ran with extraction in containers and mounted through FUSE in separate QEMU guests. Accessibility, native x86-64 and physical MIDI on Linux remain unverified.
- **Linux installer** — The [one-line command](linux.md#desktop-downloads) passed installation, repeat installation and removal on Ubuntu 24.04 and Debian 13. The menu launcher opened the editor in a virtual display on each system. ARM64 ran directly. The x86-64 launch test used an explicit QEMU invocation in the test launcher because Docker rejected direct execution. [Offline tests](../tool/test_linux_installer.py) cover failed downloads, checksum mismatches, conflicts and preservation of user files.
- **Web** — The [published editor](https://openhkamps.github.io/OpenMeister40/) matched the tagged JavaScript build. Chrome showed the expected version, reloaded without requesting MIDI, imported a synthetic bank and passed the connected editor checks below.

### Connected editor checks

The [compiled Chrome check](../tool/check_web_poll.cjs) uses synthetic Web MIDI ports. It reproduced the previous panel collapse and then passed in 1.0.0-beta.4. A Reverb drag crosses a deliberately delayed five-second settings reply. Global Settings remains usable through the next check. The page stays loaded and sends no MIDI writes.

[Widget tests](../test/device_dialogs_test.dart) verify that a manual read keeps the panel at full size while showing progress. [Session tests](../test/wired_session_test.dart) exercise a simulated connection. The wired tests include a silent cable, Store expiry and recovery without replaying edits.

The [connection and mute tests](../test/device_dialogs_test.dart) use simulated MIDI. Two empty scans leave the controls clear and the connection bar updates when a device appears. A matching mute readback updates the lamp without a success message. Errors and an interrupted Live session still get a separate notice.

### Earlier unpublished desktop candidates

The following results apply only to local packages from [the 1.0.0-beta.3 source tag](https://github.com/OpenHKAmps/OpenMeister40/tree/v1.0.0-beta.3) using Flutter 3.50.4. Those desktop packages were never published. These package checks did not contact an amp. See the separate wired Deluxe 40 results below.

- **Mac** — The extracted universal ZIP passed signature, architecture, metadata, notice and private-path checks. Isolated copies with a test app ID launched on Apple silicon and under Rosetta. Synthetic file imports and duplicate launches kept one instance. Physical Intel Macs, downloaded-file Gatekeeper behavior and notarization were not verified. The beta is ad hoc signed.
- **Linux** — Each AppImage and Debian package was built twice from the same bundle on Ubuntu 24.04 with identical bytes. All eight combinations of format, architecture and Ubuntu 24.04 or Debian 13 passed launch, duplicate-window, synthetic file import and exit checks under Xvfb. Debian install, desktop associations and purge passed. The minimal images needed package documentation enabled. GTK logged accessibility warnings.
- **Limits** — ARM64 ran directly in Linux containers. x86-64 ran under emulation. Docker rejected automatic x86-64 AppImage execution, so the unchanged files ran with explicit QEMU. The Xvfb tests used `--appimage-extract-and-run`. Native x86-64, accessibility and physical Linux MIDI remain unverified.
- **FUSE** — In separate ARM64 and x86-64 QEMU guests running Ubuntu kernel 6.8 and FUSE 3, an unprivileged user mounted each original AppImage with `--appimage-mount`. The mounted executable matched the release bundle by SHA-256. This check covers mounting and reading files, independently of the GUI launch tests.

## Official app comparison, December 31, 2026

- **Static inspection.** [GM40Remote 1.1.1 (25022702)](research.md#installed-app-inspection) supplied the document identifier, MIME type, editor behavior and protocol evidence. Both Apple targets import the declared type. [All 90 local factory records](research.md#installed-factory-tables) matched by name and 16-byte representation. No reference data ships in the editor.
- **File exchange.** The [archive check](libraries.md) compared all 13 pinned artist libraries and a synthetic Apple Foundation archive after Dart re-export. All 14 graphs matched and Foundation decoded every export. That check did not use the official app. The [January 1 Mac test](#official-app-re-import-on-mac) covered a separate synthetic library.
- **Library actions.** [Manager tests](../test/library_view_test.dart) cover occupied and empty destinations, cancellation, duplicate titles and credits. [Save and reopen](../test/managing_metadata_test.dart) checks archive metadata. [Multiple selection](../test/memory_selection_test.dart) covers stale choices, cancellation and recovery. [Export tests](../test/backup_fidelity_test.dart) decode generated ZIP members and compare portable archives. A mobile share sheet was not exercised.
- **Simulated MIDI.** [Effect feedback](../test/session_feedback_test.dart) and [wired route](../test/wired_session_test.dart) tests cover all three level and switch pairs, overlapping sweeps, a newer switch event, missing or late replies, drafts and disconnects. A sweep causes at most one deferred settings request after it settles. [Tap tempo](../test/tap_tempo_test.dart) and [comparison markers](../test/workstation_test.dart) have independent tests.
- **Store.** APP and Simulator recalled all eight bypass combinations with the original native levels on enabled effects. [A simulated wired review](../test/gm40_bank_commands_test.dart) verified the selected slot and protected source. No physical bypassed Store was attempted.
- **Amp defaults.** [Dialog tests](../test/device_dialogs_test.dart) exercised the review on a simulated wired route. Cancelling a review sent no configuration change. Selecting the routing defaults changed only the channel and Omni fields. No physical reset was attempted.
- **Physical check.** Initial probes saw the USB adapter but received no reply. After the connection recovered, both CoreMIDI and the app received model, settings and edit-buffer replies. The cause of the earlier silence is unknown.

### Wired native levels

On December 31, 2026, one wired GM40 on firmware 1.16 accepted a [single-parameter write](protocol.md#native-levels) changing only the low bit on each of 11 levels. Bass, Mid, Treble, Gain and Volume went from 127 to 126. Modulation Intensity, Delay Feedback, Delay Level and Reverb went from 0 to 1. Resonance went from 100 to 101 and Presence from 215 to 214. Each change was reversed individually. Every step had an echo, a matching edit-buffer read and unchanged settings.

The production Workstation and transport then sent Bass 127 → 126 → 127 → 126 → 127 through Live, Revert, Redo and a final edit. All four echoes matched, even though each value projects to CC 63. Both runs ended with two exact reads of the original panel and settings. Speaker Off remained active. These tests did not measure audio, write presets or run the full updated Audition sequence. [Audition](../test/wired_audition_test.dart) used a simulated wired peer.

### Wired modulation

On December 31, 2026, three diagnostic runs on a wired Deluxe 40 with firmware 1.16 checked 66 edits of field 12 with modulation intensity at zero and Speaker Off. Rates 6 and 7 survived all four types. From those starting rates, CC12 value 127 produced 254 and 255 respectively. CC26 values 12 and 13 both gave rate 6. Values 12, 15 and 127 gave 6, 7 and 63 in every type. Audio was not checked.

The production Workstation and Live transport then moved through packed values 6, 7 and 199. Revert returned 0 and Redo returned 199. A fresh panel confirmed 199 with every other byte unchanged. All four runs restored and twice confirmed the original panel and settings. They wrote no presets, power settings or global settings.

### Wired Delay Time

On December 31, 2026, one Deluxe 40 on firmware 1.16 answered over wired USB MIDI on macOS. The diagnostic read the current tone and settings after each change. Standalone CC4 inputs `1, 6, 7, 53, 54, 63, 64, 80, 100, 126, 127, 0` returned twice the input. Native command `04`, parameter 4, returned each of `13, 107, 128, 129, 254, 255, 0` exactly.

| Input | Panel code | Calculated ms | Display BPM |
| --- | ---: | ---: | ---: |
| CC4 at 53 | 106 | 595 | 101 |
| Native at 107 | 107 | 600 | 100 |
| CC4 at 54 | 108 | 605 | 99 |
| Native at 13 | 13 | 118 | 510 |
| Native at 255 | 255 | 1360 | 44 |

A separate headless run through Workstation and the production Live permit sent codes `107 → 0 → 107 → 13 → 255 → 0`. The second and third messages used Revert and Redo. Each write had a matching native echo. Panel reads after Redo and the final three edits matched the expected delay and every unrelated byte. Two final panel and configuration reads matched the starting payloads. No preset, power or global settings were written.

[Conversion tests](../test/amp_test.dart) cover all integer BPM inputs from 44 to 1176. [Simulator readback](../test/session_test.dart) covers all 256 codes and confirms the bank stays unchanged. The [editor](../test/editor_test.dart), [APP and simulator](../test/workstation_test.dart), [wired fixture](../test/wired_session_test.dart) and [Web MIDI fixture](../test/browser/web_midi.dart) cover gestures, storage, permission checks and transfer. The full revised Audition sequence used a simulated amp. Audible timing, physical browser operation of this change and other firmware remain unverified.

### Wired effect bypass

On December 31, 2026 a Deluxe 40 running firmware 1.16 responded through the macOS USB MIDI driver. A headless probe used the production Live path at `1753b6d`. Each effect started at native level zero. After explicitly bypassing each effect, sending only its level CC at value 1 produced native 2 and **left bypass set**. The editor gesture at value 2 then sent the level followed by the switch at 127. Each readback showed native 4 and a cleared bypass bit.

| Effect | Level CC | Switch CC | Settings byte 1 after level alone → after editor gesture |
| --- | --- | --- | --- |
| Reverb | 29 | 54 | 8 → 0 |
| Delay | 28 | 53 | 4 → 0 |
| Modulation | 1 | 52 | 2 → 0 |

All 18 control messages were transient. Each effect returned to its starting value. Two final panel and settings reads matched the starting payloads exactly. No preset, power or global setting was written. The [regression test](../test/wired_session_test.dart) models those readbacks. This checks MIDI control and status, not the audible result or a physical knob turn.

### Desktop and browser checks

Analysis, 836 host tests and 16 headless probe tests passed. Chrome passed 63 tests, skipping one native WMI heartbeat test covered on the host. Four PowerShell-dependent tooling tests were skipped on this Mac.

The [compiled web editor](../tool/test_web_instance.cjs) passed simulated permission and storage checks, desktop resizing and Feedback navigation in an isolated Chrome profile. The script intercepted GitHub navigation before it left the test browser. A two-memory ZIP downloaded successfully. A synthetic 4,108-byte SysEx report imported through the browser file picker and downloaded byte for byte, including reserved fields. A separate synthetic GM36 file exercised both Cancel and Import copy. These tests used local builds and no MIDI ports.

The macOS universal build passed strict signature validation and isolated cold, warm and forced-open document delivery. Opening the same synthetic file three times kept the original memory active and produced three copies with distinct names. All other archive fields matched across the three copies. After a Dart-only change the native Flutter payload and the outer signature both changed and passed verification. The embed phase declares its framework outputs to avoid a stale outer signature on incremental builds. This checks local ad hoc signing only.

Linux ARM64 and emulated x86-64 builds passed dependency checks and isolated Xvfb launches with and without D-Bus. Both retained 12 queued documents across a normal close. ARM64 also passed 91 focused tests for the editor, library, Feedback and simulated auditions. An earlier revision passed 132 focused tests. An incremental ARM64 bundle contained an empty Flutter test manifest and failed the package file check. A [clean build](linux.md#build-and-run-the-deluxe-40-editor) passed the same check. The no-bus harness logged ATK warnings. These tests did not access MIDI hardware.

## Startup preset address

On December 30, 2026 a wired Deluxe 40 identified itself as firmware 1.16. Two matching panel replies bracketing two matching bank reads reported `7F 7F 01`. No stored record matched all 32 panel bytes. The checks ran in memory without writes or persisted captures.

Across 153 earlier incoming edit-buffer reports from the wired command experiments, byte 12 stayed at 1 across all four channels. These observations establish repeatability on one setup. Those earlier reads had no independent preset reference.

A subsequent supervised test on firmware 1.16 sent one Program Change for preset 94 (24B). The requested panel address changed from 1 to 93 and stayed at 93 across two reads after a user-reported restart. Speaker Off was reported before and after recall. Two bank reads agreed before recall and a third matched afterward. This was an external diagnostic.

After restart, only Resonance and Presence differed from the stored record. The Global EQ flag was set, consistent with the manual’s description of the Master section. No immediate pre-recall EQ values were retained for comparison. This single test does not validate all addresses, firmware versions or configuration bits.

The [editor tests](../test/device_dialogs_test.dart) cover the reported address, the A–D indicator, conflicting reports, explicit program changes and Store protection.

## Display and MIDI settings

[Simulated wired tests](../test/device_dialogs_test.dart) exercise direct Global EQ and Global Power Soak switches, the speaker interlock, preservation of unrelated bits and readback. The [wired follow-up](#december-30-wired-follow-up) checked both mode changes through the headless Workstation. The switches have only been tested with synthetic MIDI.

On a firmware 1.16 Deluxe 40 with no cabinet reported by the operator, two consecutive configuration reads returned a clear candidate jack bit while the panel reported Speaker Off. After the operator powered up for the 16 Ω mono cabinet test on December 30, 2026, a passive CoreMIDI listener observed a configuration report and a panel report. Two subsequent read-only configuration requests returned the same payload as the first report (hex `10 00 24 01`). All three checksums passed. Byte 3 bit 0 was set in all three. The listener cannot establish whether another client requested the first report.

The operator reported that with 20 W selected, the amp switched to Speaker Off only when the plug was removed at the head. Disconnecting the cabinet end first produced no reported switch. Two passive listeners saw the same single configuration event at 02:11:13 UTC on December 31 (`10 00 24 02`). Bit 0 cleared and bit 1 also changed. The event carried no wattage. No separate Power Soak parameter report accompanied it. This supports plug detection at the head on this unit. It cannot verify cabinet wiring, impedance or load integrity.

At 02:15:41 and 02:15:50 UTC the listener saw the plug bit set again with panel reports. The later parameter 30 event at 02:15:53 was over four minutes after the disconnect. Its cause is unknown.

The simulated recheck test covers a status change between display and confirmation.

The [Chrome MIDI fixture](../test/browser/web_midi.dart) checks automatic settings retrieval after identification. [Wired session tests](../test/wired_session_test.dart) cover startup interruption, repeated setup events after identification, local draft protection and manual retry after a missing settings reply. These tests use simulated devices.

Show Values starts on. Version 1 of `display.json` stores this choice in the local preferences directory or the browser’s `org.openhkamp.openmeister40-preferences` IndexedDB database. No Live permission or mute state is saved. [Tests](../test/display_preferences_test.dart) cover restart, rapid toggles, unknown versions and conflicts with a newer record in both native storage and Chrome IndexedDB. A fresh Chrome profile showed values on first load and kept them hidden after a toggle and reload. The [MIDI dialog tests](../test/midi_test.dart) cover synthetic ports and the hidden Simulator shortcut. The shortcut also passed in Chrome.

## Connection countdown

The [editor test](../test/device_dialogs_test.dart) checks that the bar and MIDI settings show the same countdown and manual Retry. [Synthetic wired sessions](../test/wired_session_test.dart) cover silent amps, interrupted reads, Store pauses and identity conflicts. [Port tests](../test/midi_test.dart) and [WMI tests](../test/wmi_scan_test.dart) check that three failed retries stop the cycle.

A local Chrome build with a simulated, silent Web MIDI device sent one initial panel request and three retries. The next request required a click on **Retry**. This limit and countdown have not been tested with a physical amp.

## Physical connection recovery

On December 31, 2026 UTC, the headless macOS Workstation at `dd27a85` disconnected and reopened a wired USB MIDI route twice. Disconnect cleared identity and Live permission. Reconnection identified firmware 1.16 with Live off. The reported address stayed at 24B and all 32 panel bytes matched across each reconnect. Two reads of stored 24B agreed. Only Resonance, Presence and Power Soak differed from the live panel, consistent with both global modes being on. The modified flag was set. These were software reconnects with the cable in place.

A read-only macOS Workstation host on December 30, 2026 observed the USB interface disappear and return. The panel and firmware 1.16 were confirmed 571 ms after the interface opened again. During a separate operator-reported power cycle, the USB interface stayed open. A missed settings reply cleared identity and panel state. The next successful automatic handshake confirmed 24B and firmware 1.16. Live stayed off. The final scheduler also postpones a check after a fresh settings reply. That timing refinement has automated coverage only.

The same host observed 14 physical Reverb reports. All matched the editor’s raw value. The indicator went off at zero and on at the next positive report (7). A later configuration read showed Reverb unmuted. This does not verify the separate case of turning the knob while explicitly bypassed.

## Post-review wired check

On December 31, 2026 UTC, a headless macOS run at `2b32543` used the production Workstation and MIDI transport with one Deluxe 40 on firmware 1.16. Closing and reopening the MIDI connection confirmed the same amp model, 24B (preset 94), 20 W and settings. Global EQ and Global Power Soak were on. Two reads of stored 24B agreed. Its only differences from the panel were Resonance, Presence and Power Soak.

- **Mute** — CC9 values 127 and 0 set and cleared mute. Fresh settings reports confirmed both changes.
- **Revert** — a Live Feedback edit sent CC27 value 1. Revert sent 0. Native field 27 returned 2 then 0. All 32 tone bytes matched the starting values.
- **Recall** — after a second Feedback edit, Program Change 93 recalled the same slot, 24B. Two panel replies agreed and Feedback returned to 0. Recall cleared the original modified flag. One more edit and Revert restored it.

The final panel, stored 24B and settings matched their initial reads, including global Resonance and Presence at 100 and 215. The session ended with Live off and MIDI disconnected. No presets were written and no power command was sent. This check covered one stored slot. It did not test audio, the packaged UI or the full bank.

## Revert and Redo

[Session tests](../test/tone_revert_test.dart) cover exact APP data, simulator channel changes, stale actions and interrupted output. If a physical knob moves while another control is being edited, Revert uses its last reported value before the first app edit to that knob. This also has synthetic coverage for shared modulation and delay fields. A [synthetic MIDI peer](../test/wired_audition_test.dart) checks the UI and outgoing Reverb messages, including a physical-style edit before the first app edit. [Preview tests](../test/revert_editor_test.dart) check mouse and touch. Live delivery is optimistic, as for individual edits. A later [wired delay edit](#december-30-wired-follow-up) exercised both Revert and Redo. Physical playback and the confirmation gestures remain unverified.

The [Reverb knob test](../test/wired_audition_test.dart) covers explicit bypass, passive reports, one automatic enable across multiple edits, Revert, Redo and zero-level bypass. The [wired session tests](../test/wired_session_test.dart) simulate native knob reports with bypass held or cleared and newer switch input during a delayed reply. Hardware verification of these sequences is pending.

## Global Mute

The [editor test](../test/device_dialogs_test.dart) exercises one tap per toggle with simulated replies. It checks that overlapping taps produce only one CC 9, stale feedback blocks output and Live stops. Earlier physical tests verified the controller values and mute flag. The [headless follow-up](#december-30-wired-follow-up) also exercised the current Workstation toggle path. It did not exercise the tap gesture.

## Cross-platform wired controls

The [automated Chrome test](../test/browser/web_midi.dart) uses the real Web MIDI plugin with synthetic ports. It covers startup notification, panel and bank reads, identification, a Live Reverb CC and disconnection. Native platform variants use an injected driver. An early browser trial and a separate CoreMIDI check got no matching reply. The [later wired test](#wired-live-checks-in-macos-and-chrome) succeeded in both apps.

## Standalone desktop checks

### Browser startup and MIDI access

The [startup tests](../tool/web_instance.test.cjs) cover missing JavaScript, HTTP, missing or blocked Web Locks, tab handoff, failed library access and startup failures. The [Chrome checks](../tool/test_web_instance.cjs) run the page with JavaScript disabled and verify the secure link, help and retry actions. With [`--built`](../CONTRIBUTING.md#pull-request-checks), they block IndexedDB, retry the real catalog, remove the Web MIDI API, then simulate a permission denial and recovery.

The [browser MIDI tests](../test/browser/web_midi.dart) check that startup makes no permission request, discovery asks once for SysEx and a successful retry clears the warning. Tests use synthetic browser permissions and ports. They do not establish how each browser presents its native permission prompt.

### Web editor layout

The [web host test](../tool/test_web_instance.cjs) checks panel dimensions, scrolling, single-tab handoff and retry in Chrome with a simulated engine. Run it [with `--built`](../CONTRIBUTING.md#pull-request-checks) to resize the compiled editor 72 times and check wheel input at different window sizes and zoom levels. The [wheel test](../test/browser/desktop_scroll.dart) covers horizontal and vertical overflow separately.

For a manual check, open a release build in desktop Chrome with the amp offline. Resize from 1366 × 1200 to 1366 × 850. The panel should stay centered horizontally and flush with the top edge. At 1024 × 810 it should fit exactly with no scrollbars. At 690 × 512, scroll over Reverb, reach the bottom right, then zoom out and restore browser zoom. Reverb should keep its value. With the entire panel visible, an unmodified wheel event over Reverb should adjust it again.

In six local Chrome resize runs per build, the original web editor at `60646eb` had 42 animation frame gaps over 30 ms. The fixed host had one. Each run used 72 viewport changes between 1366 × 850 and 566 × 475 and back, with three runs each at device pixel ratios 1 and 2. This measures browser frame timing on one Mac. It does not measure MIDI latency or performance on physical phones.

### Version display

Local macOS and web debug builds contained `1.0.0-beta.1`. Both reported numeric version `1.0.0` and build `1`. Flutter analysis, all 690 macOS host tests and 16 simulated probe tests passed. The [version tests](../tool/test_app_version.py) check that changing the beta number alone updates the native fields and that stale generated values fail validation.

Earlier local macOS and web debug builds used the test label `1.0.0-beta.2`. All 690 macOS host tests passed in that run.

At `4ace984`, before the native fields were derived from the beta number, the development label was `1.0.0-beta.1`. The [Settings tests](../test/workstation_test.dart) checked the label and license page at 1024 × 748 and at 320 × 568 with 200% text. All 690 host tests passed on macOS and Debian ARM64. Local macOS, Linux ARM64 and web builds reported numeric version 1.0.0 and build 2. The [version checks](versioning.md) used temporary Git fixtures. These results describe development builds.

### In-app help and build versions

On December 31, 2026 UTC, the help changes at `ff8eaeb` passed all 688 host tests on both macOS and Debian ARM64. The revised help screenshots were reviewed on both platforms. Release builds for macOS, Linux ARM64 and web all reported version 0.1.0, build 1. The universal macOS app passed local signature and framework checks.

Windows runner objects, resources and the document policy passed cross-platform checks. The [source identity check](windows-smoke.md#source-checks) and all four PowerShell tests passed on Debian ARM64 with PowerShell 7.7.1. [Native Windows linking and launch](windows-smoke.md#native-validation) remain unverified.

### Review regressions

On December 31, 2026 UTC, the review checks used `b74ddc4` with Flutter 3.50.4 and Dart 3.14.4. Its application code matched `eea354d`. The [parity matrix](parity.md#implementation-evidence) links the in-tree regressions. The separate, unchanged review suite originally failed 45 checks at `1b04859`. It uses temporary banks and synthetic MIDI. These checks do not repeat the physical tests or verify official app compatibility.

- **Source** — All 45 independent review checks passed, including 44 host checks and one Chrome check. Formatting, Flutter analysis, product identity, 16 probe tests, 30 Python tests and five Node tests passed. Four PowerShell tests were skipped.
- **macOS** — All 688 host tests passed on a clean archive. The universal release build passed local ad hoc signature and framework checks. Cold, warm and forced opens of synthetic memories preserved the active bank in an isolated test copy. Swift tests covered pending imports, cancellation and timeout.
- **Linux** — Debian ARM64 and emulated x86-64 both passed all 688 host tests after the bypass fix. The rerun used the locked dependencies offline at `dd27a85`. Its tree matched the local merge at `eea354d`. Both architectures also passed release builds and launcher checks. At `3586d56`, both passed startup, focus, forwarding and twelve-bank close checks with and without D-Bus. No physical Linux MIDI or GPU testing.
- **Web** — 44 Chrome tests passed. One WMI socket case was skipped. A release build in an isolated Chrome profile recovered from an injected entry-point failure, rendered after Retry and handed control to the waiting tab when the owner closed.

### Historical checks before the squash

December 30, 2026 (December 31 UTC), Flutter 3.50.4 and Dart 3.14.4. These checks used synthetic data. The [hardware restore](#full-bank-restore) ran at `a926715`. Later changes to the MIDI checks, Store precision and Revert have automated coverage only.

| Target | Result | Limits |
| --- | --- | --- |
| Source at `982d121` | Formatting, analysis, product identity, 16 simulated probe tests and 29 Python tests passed. | Four PowerShell tests skipped. |
| [Linux](linux.md#test-in-an-isolated-environment) | Release builds and 618 tests passed on each of Debian 13.8 ARM64 and emulated x64. Both passed startup, focus, file handling and twelve-bank close checks with and without D-Bus. | Xvfb software rendering. GTK accessibility warning without D-Bus. No physical GPU or ALSA MIDI test. |
| [macOS](desktop.md#checking-macos-locally) | 618 tests passed. A clean universal release build at `d55b306` passed the local bundle and entitlement checks and signature checks on the app and all three frameworks. The Swift instance tests passed. | The incremental debug build needed a fresh outer ad hoc signature. No launch of this release build, Developer ID signing or notarization. |
| Web | Web build passed. At `d55b306`, 43 Chrome tests passed, including the five preference tests also run on macOS and both Linux targets. | One WMI socket test skipped in Chrome. Web MIDI used simulated ports. |

### Earlier desktop checks

December 29, 2026. These development checks used no physical amplifier or official app.

| Area | Observations | Limits |
| --- | --- | --- |
| Source | Formatting, analysis, product identity, 503 Flutter tests, 16 fake probe tests and 29 Python tests passed. | Four PowerShell tests skipped. |
| [macOS](desktop.md) | Universal build launched on Apple silicon and under Rosetta. Duplicate launches preserved one window. Finder handoff and immediate close preserved twelve synthetic libraries in an isolated profile. | Ad hoc signing only. No physical Intel machine, Developer ID or notarization. |
| [Linux](linux.md) | Debian 13 ARM64 and emulated amd64 passed launch, duplicate focus, document handoff and queued close with and without D-Bus. | Xvfb software rendering. Physical graphics and MIDI untested. |
| [Migration](desktop.md#bringing-over-an-earlier-library) | Synthetic tests covered ordering, duplicates, damaged files and protection. | Injected picker. Real permissions and user catalogs untested. |

## Hardware evidence

Some early diagnostics used the shared source tree before the projects split. Their revisions belong to a separate history. The wired tests did not establish audio behavior, wireless operation or official app compatibility.

## Wired Deluxe 40 read test, December 29, 2026

The first probe received no frames. After a wiring check, the macOS probe at `71c732f` received a 16-byte configuration, a 47-byte edit buffer and two identical 4,108-byte bank replies in about 1.37 and 1.34 seconds per bank. A later software reconnect preserved the bank. A restricted editor host received all 19 Reverb reports. See [wired analysis](wired-evidence.md) and [editor replay](probe-analysis.md#editor-replay).

## December 30 wired follow-up

On December 30, 2026 (local time), one wired Deluxe 40 reported firmware 1.16. The headless Workstation used CoreMIDI. Each of the four checks ended with the original panel and configuration, including the already-set modified flag.

| Workstation operation | Observed readback |
| --- | --- |
| Delay edit → Revert → Redo → Revert | CC4 values 44, 0, 44, 0 produced native parameter 4 reports of 88, 0, 88, 0. The editor displayed 503 and 51 ms. These are calculated times. |
| Global Mute on → off | CC9 values 127 and 0 produced matching parameter reports and the global mute flag set and cleared. |
| Global EQ off → on | Configuration payload byte 2 bit 2 cleared and returned while Global Power Soak stayed on. |
| Global Power Soak off → on | Configuration payload byte 2 bit 5 cleared and returned while Global EQ stayed on. |

A separate authorized direct CoreMIDI diagnostic used a connected speaker with Master at zero. CC30 values 65, 39, 0, 90, 115 and 90 corresponded to panel ordinals 2, 1, 0, 3, 4 and 3. All other panel fields held. This sampled the five sectors without measuring their boundaries, output wattage or attenuation.

For Program Changes 0, 1, 64, 127 and 93, two readings of edit-buffer byte 12 matched each zero-based program in turn. The panel continued to report 20 W. On returning to program 93, Resonance and Presence were each one native step below the pre-session values. Restoring fields 24 and 25 to 100 and 215 respectively returned the exact starting panel. These observations strengthen the address hint on this unit. They cannot establish a safe automatic return slot.

No presets were stored and audio was not verified. The direct diagnostic bypassed the app's command path. This follow-up does not establish a fresh bank comparison, persistence across restart or shipped UI behavior.

## Wired Live checks in macOS and Chrome

On December 30, 2026 (December 31 UTC), the macOS debug app and a local web build in Chrome at revision `a00bfe5` used the same wired USB MIDI interface on one Mac. The operator confirmed an idle rig with the cabinet connected, Master at zero, Store off and other controllers disconnected. Chrome already had MIDI permission.

In each app, **Connect amp** automatically selected the duplex interface and identified a Deluxe 40 running firmware 1.16. Both opened at 24B (preset 94), 20 W, with Live off. After opting in, one wheel step moved Delay Feedback from 0% to 1%. **Read current tone** confirmed 1% and turned Live off. Re-enabling Live and reversing the step returned Feedback to 0%. Both apps then disconnected.

A passive CoreMIDI listener observed channel 1 CC27 echoes of 1 and 0, with native parameter 27 reports of 2 and 0. Only byte 21 (zero-based) changed in the requested 32-byte tone. The Mac app reread the restored tone. After Chrome showed 0%, two independent panel and status reads confirmed the original slot and all 32 bytes, including Resonance 100 and Presence 215. Both global modes stayed on. Status changed from `[16, 0, 36, 1]` to `[16, 0, 36, 3]` after the first edit. The modified flag stayed set despite the exact tone match.

No Store, recall, mute, power or global command was sent. This check did not compare the bank, measure audio or exercise a distributed build.

## Full bank restore

On December 30, 2026 (December 31 UTC), a headless macOS host used the production Workstation, transfer journal and wired driver at `a926715` with one Deluxe 40 running firmware 1.16. The operator authorized both passes and confirmed the rig was idle. Two full bank reads matched all 128 individually addressed records. The private backup was reopened and verified before writing.

| Pass | What was verified |
| --- | --- |
| Change | Only the low bit of each preset’s Reverb level changed, one native step up or down. All 128 records matched the temporary target. |
| Restore | The protected original was selected as the source. All 128 destinations differed. The amp acknowledged each restore and both final 4,108-byte bank replies matched the original byte for byte. |

Each pass used two matching backup reads, a fresh bank check, an addressed check before each write, a checksummed 13-byte ACK, an exact addressed readback and a complete final bank read. Both journals recorded 128 verified slots. A separate check of the recorded traffic confirmed all 256 writes and readbacks in order. ACKs arrived 32.1–42.6 ms after dispatch on this setup. The harness added pacing between requests.

The final unsaved tone at 24B, 20 W and the full settings report matched the start, including the previously set modified flag. The test kept the Power Soak level of every stored preset unchanged and sent no power, global setting or program change. This verifies an uninterrupted restore on one unit. The packaged confirmation UI, persistence after power cycling and physical interruption recovery remain unverified.

The [synthetic round trip](../test/wired_store_policy_test.dart) exercises both passes without a physical port. A separate rehearsal stopped on a negative ACK and a conflicting preflight. The [earlier single-slot replay](command-replay.md#store-and-restore-replay) covers a different test.

## Wired recall and Power Soak

On December 30, 2026 (December 31 UTC), the macOS Workstation used the production MIDI driver, transport and session with one wired Deluxe 40 reporting firmware 1.16. The operator confirmed the cabinet, Master at zero and Store off. Global EQ and Global Power Soak were on. Two bank reads agreed. The panel matched 24B outside the global controls.

A first 5 W change took effect but verification stopped on an unexpected parameter report. A separate native return to 20 W reported parameter 30 value 95 for CC30 value 93. The app now tolerates feedback in the same sector and still requires the selected step in a requested panel.

| Guarded operation | Observed MIDI response |
| --- | --- |
| 20 W → 5 W → 20 W | CC30 values 62 and 93 echoed. Parameter 30 reported 64 and 95. Requested panels returned ordinals 2 and 3. |
| 24B → 1A → 24B | Program Changes 0 and 93 echoed. Two requested panels per target agreed on slot and all 32 tone bytes. Power stayed at 20 W. |

The final status read succeeded after each command. Paired bank reads before and after the four commands matched byte for byte across all 128 slots. No Store command was sent. At 1A, Resonance and Presence had moved from 100 and 215 to 99 and 214. The same values remained at 24B. A separate native correction restored the two original values. Two further panel reads matched the exact starting tone. The modified bit was set after correction. The [follow-up](#global-eq-across-recalls) isolated the change from the editor and CC30.

For recall and power changes, the [editor controls](../test/device_dialogs_test.dart) and [Chrome Web MIDI path](../test/browser/web_midi.dart) used synthetic devices. [Session tests](../test/wired_recall_power_test.dart) cover all five steps, conflicting reports, cable status changes and interrupted readback. The headless hardware run did not measure audio or actual output power.

## Global EQ across recalls

On December 30 local time, a separate CoreMIDI diagnostic bypassed OpenMeister on the same Deluxe 40 (1.16). Global EQ and Global Power Soak stayed on. Each Program Change returned an echo and a stored record. The values below come from two matching **requested edit buffers** per target, in native Resonance / Presence units.

| Starting at 24B | Action | Readback |
| --- | --- | --- |
| 100 / 215 after correction | Recall 24B twice, then 1A and 24B | 100 / 215 throughout |
| 103 / 212 after native edits | Recall 1A and 24B | 103 / 212 at both |
| 100 / 215 restored, then power cycled by the operator | Read twice before any recall | 100 / 215 |
| 100 / 215 after restart | Recall 1A, then 24B | 99 / 215 at both |
| Restore only Resonance to 100 using native parameter 24 | Repeat 1A and 24B | 100 / 215 at both |

The amp reported a one-step shift without any editor conversion, Power Soak command or EQ edit between restart and recall. It did not accumulate on the return trip. One restart does not establish a repeatable trigger, an internal cause or an audible effect. OpenMeister displays the confirmed values and sends no automatic correction. [Synthetic tests](../test/wired_recall_power_test.dart) cover both observed shifts and unchanged EQ.

The final tone matched the starting tone at 24B and 20 W, with the modified flag clear. All 128 stored records matched byte for byte. No Store or global setting change was sent.

## Wired command series

In this earlier series, one wired Deluxe 40 reported firmware 1.16. The final unsaved panel, settings and 128 stored records matched the originals byte for byte. Speaker Off was preserved. Exact recovery sometimes required diagnostic native commands.

| Evidence | Result | Boundary |
| --- | --- | --- |
| Starting state | Two matching bank reads, panel and setup. All 128 individually addressed records matched. The sounding panel matched no stored record. | The edit-buffer address did not identify a safe return slot. No outbound Program Change. |
| [Controller experiments](command-replay.md) | 22 control cycles and 13 additional checks, including all 21 Live controllers, soft gain and volume, and mute. 58 complete command-session bank replies matched. | 24 distinct manual controllers at selected values. No CC30, no change to global EQ or Power Soak mode. The speaker connection was unconfirmed. |
| Unexpected results | An effect flag differed from the earlier interpretation. The interrupted volume-pedal and mute tests required separate recovery captures. At 127, the pedal commands did not reliably restore the exact native level. | The replay checks recovery sequences together. Aborted attempts are retained separately. The app never automatically retries a failed write. |
| Audition and setup | 19 Live messages with global EQ active. The following reports agreed at controller resolution. Exact recovery used three native corrections. MIDI channel and Omni changes returned to the original setup. | Diagnostics used exact native commands for recovery. Audition in the editor has no automatic rollback. Receiver filtering and the 21-message local EQ variant still require hardware checks. |
| [Workstation Store and restore](command-replay.md#store-and-restore-replay) | One native Reverb step in slot 128, then a full-bank comparison and differential restoration of that one record. Both checksummed ACKs, addressed replies, paired reads, catalog reopen and journals passed. | This run changed one slot. See the later [full bank restore](#full-bank-restore). |
| Model detection | The first connection required a second panel read after a port setup event. Two firmware replies arrived in about 52 and 55 ms. Four more bank replies and both configuration reads matched across a software close and reopen. | The hardware host explicitly reread the panel. Automatic rechecks after setup changes have fake-driver coverage. MIDI model identification does not establish a unique serial number. |

The [Store replays](command-replay.md#store-and-restore-replay) distinguish the transfer engine from the Workstation trial. The [protocol measurements](protocol.md#wired-gm40-measurements) cover timing and readback.

## Earlier platform tests

At pre-split revision `459085b`, Chrome imported, exported, reloaded and re-exported one manufacturer memory. Both exports matched byte for byte and preserved 128 presets, metadata and selection. The original encoding differed. Android emulator tests covered warm VIEW and SEND. An iPad simulator displayed the portrait editor. Physical mobile devices and [Windows runtime](windows-smoke.md) remain unverified.

- [CoreMIDI fixture](../tool/coremidi/check.sh) passed virtual duplex traffic, a 4,108-byte synthetic bank fragmented across 24 native packets and unplug detection. The engine used a real plugin in a separate host. No physical destination was opened.
- [WMI transport](midi.md) passed local TCP and UDP tests, including fragmented replies, reconnect and no replay. MIDI input and output counters are driver-level observations. A delivery callback is not a hardware ACK.
- All 13 [pinned downloads](../tool/gm40_sources.txt) passed independent Python graph comparison and Foundation surrogate decoding after re-export. All 1,664 slots passed simulated import, recall, comparison and recovery. The alternate [text exchange](text-bank.md) also passed a Qt storage component check.
- The [editor](editor.md) uses independent drawings. Screenshots were visually compared at 1024 × 748 excluding the system bar. The reference shows an older build. Exact visual identity remains unverified.

## Optional platform checks

After dependency setup, select only the checks for your host. The [CoreMIDI check](midi.md) uses virtual endpoints on macOS. The iOS build is unsigned. For browser persistence tests reuse the same localhost origin.

```sh
flutter build macos --debug
tool/coremidi/check.sh
flutter build ios --release --no-codesign
flutter build apk --debug
flutter build web --release --no-web-resources-cdn
```

## Building a standalone macOS snapshot

A local archive build avoids placing the Xcode database on a synchronized mount. Run from a committed checkout.

```sh
work=$(mktemp -d)
git archive HEAD | tar -x -C "$work"
(cd "$work" && flutter pub get --enforce-lockfile && flutter build macos --release --no-pub)
python3 -B "$work/tool/check_macos.py" "$work/build/macos/Build/Products/Release/OpenMeister.app"
```

A successful check covers local build policy. See the [distribution limits](desktop.md#distribution-remains-separate) before sharing a binary.
