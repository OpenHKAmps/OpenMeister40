# GrandMeister Deluxe 40 wire protocol

The [Dart codec](../lib/protocol/sysex.dart) handles model-specific SysEx and a separate universal identity exchange. Supervised wired tests on a Deluxe 40 reporting firmware 1.16 covered panel, configuration, bank and all 128 addressed reads, selected parameter edits, a single-slot restore and a [full bank restore](verification.md#full-bank-restore). See the [command ledger](commands.md) and [session requirements](session.md#modes-and-safety). These observations do not validate a shipping build, another firmware, audio behavior or official app interoperability. No official app trace or first-party SysEx specification was used.

## Evidence and provenance

| Source and exact revision | Evidence | License review |
| --- | --- | --- |
| [GM40Remote 1.1.1, build 25022702](research.md#installed-app-inspection) | Static inspection of message construction, reply handling and archive metadata | Proprietary. No code, assets or binaries included. |
| [fredzo/Hughes-KettnerRemote](https://github.com/fredzo/Hughes-KettnerRemote/tree/e3cc8535f6580f92db546e56bc423d550449660d) | Ctrlr Lua files generateMidi, onMidiMessage and initPanel show request vectors, packed records, config and ACK workflow. Only the GM40 branches apply. | No project-wide license found. Use for protocol observations only. |
| [altern67/GM40Remote](https://github.com/altern67/GM40Remote/tree/e6bac8c487598be319e3f8f6e140e5caa0788aa3) | PROTOCOL.md and gm40midicontroller.cpp agree on primary frame layouts. Config and ACK differ from fredzo. | GPL v3 license file. No code incorporated. |
| [markovcd/HughAndKettle](https://github.com/markovcd/HughAndKettle/tree/300fe04267a3da2146e0241004d6a82a0c2841a8) | The [upstream WMI-1 report](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/docs/wmi-1.md) describes firmware 1.16 hardware observations. The ValueBlockTest and ControlReportTest files supply published data vectors for independent decoding here. | MIT. [Notice for the capture data](capture-notice.txt). No implementation reused. |
| [nruffing/hkampcontrol](https://github.com/nruffing/hkampcontrol/tree/97b4953fd29db1f3408bb615d137e13d6a92d892) | CC and Program Change editor. No SysEx evidence found in search. | MIT. No code incorporated. |
| [mba/grandmeister-editor](https://github.com/mba/grandmeister-editor/tree/15ab1b46c54536e0ada0c678d42880d95982031a) | Product documentation and notices. No open editor source identified. | Proprietary freeware. No code or assets incorporated. |

Local private snapshots under `.research/protocol/` include repository histories
at depth one, the GitHub repository search response, versions.txt with URLs,
revisions and SHA-256 of each git archive, and SHA256SUMS for individual files.
Check with `(cd "${OPENMEISTER_RESEARCH:-.research}/protocol" && shasum -a 256 -c SHA256SUMS)`.
These are outside the application and Git.

## Frame and direction

A complete frame has this shape in hex. Reassemble fragmented MIDI input and
strip interleaved real-time messages before decoding.

```text
F0 00 20 44 00 10 00 dd 00 cc  [payload]  xx F7
```

The editor uses dd = 09, the amplifier dd = 0A. Ignore editor echoes as
state evidence. The check byte xx is the bitwise XOR of **every** preceding
byte starting at F0, masked with 7F. This is equivalent to starting at 14 hex
and folding bytes from offset 4. All inner bytes must fit seven bits.
The possible short ACK exception appears below.

| cc hex | Source | Total bytes | Payload and interpretation |
| --- | --- | ---: | --- |
| 00 | Editor | 15 | Request one slot with 00 00 ss or edit buffer with 7F 7F 00 |
| 01 | Editor | 12 | Request all 128 slots |
| 11 | Editor | 12 | Explicit factory bank request on a verified wired route |
| 51 | Amp | 4108 | Factory bank. Keep separate from the stored user bank. |
| 10 | Editor | 12 | Request configuration |
| 04 | Either | 15 | Controller ID, high and low parts of raw value |
| 40 | Either | 47 | Three address bytes, one 32-byte record |
| 41 | Amp | 4108 | 128 contiguous records, ordered by slot starting at offset 10 |
| 4F | Amp | 12 or 13 | Status 7F indicates ACK, others treated as failure. The 12-byte variant lacks a check byte. |
| 50 | Either | 14 or 16 | Conflicting configuration layouts below |

Only 00, 01, 10 and 11 request shapes pass `GmSysex.isReadRequest`. The decoder also accepts frames used only by simulators, diagnostics or third-party editors. A decoded message does not authorize transmission. In particular, the [wired policy](../lib/midi/guarded_write.dart) does not expose arbitrary command 04 parameter writes or 40 edit-buffer writes.

### Native levels

The [Live permit](../lib/midi/live_permit.dart) constructs command `0x04` with payload `field (code >> 7) (code & 127)` for codes 0–255. The [level fields](../lib/amp/parameters.dart) are 1, 21–25, 27–29, 56 and 57 (decimal). Each must also be in the active grant for the identified wired GM40 and selected APP channel. SysEx carries no MIDI channel. The transport rechecks the grant before handoff.

[Wired checks](verification.md#wired-native-levels) on one firmware 1.16 unit confirmed a one-step change and return for each field by echo, panel and settings checks. The production Live path also exercised Bass (21) through 127 → 126 → 127 → 126 → 127 with Revert and Redo. Two final reads confirmed restoration. These checks did not measure audio.

### Native Delay Time

The [Live permit](../lib/midi/live_permit.dart) accepts a delay code from 0 to 255 on an identified wired GM40 with control 4 enabled. It constructs command `04` with payload `04 (code >> 7) (code & 127)`. The second `04` selects Delay Time. Only the dedicated method can issue this native edit. The ordinary Live sender accepts CCs only. Pending native edits use the same queue and revocation checks as CCs.

[Wired readback](verification.md#wired-delay-time) confirmed odd codes that a standalone CC4 skipped. Incoming CC4 sets the high seven bits and clears the low bit. A paired CC36 can supply that bit, as [six wired checks](verification.md#factory-bank-and-native-controls) showed. The editor does not generate CC36.

### Modulation type and rate

Field 12 packs the type in bits 7–6 and rate in bits 5–0. The installed GM40Remote encoder and decoder and [wired measurements](verification.md#wired-modulation) agree on that split. For a previous byte `p` and controller value `v`, these rules match the sampled firmware 1.16 replies.

| Input | Resulting field 12 |
| --- | --- |
| CC12 | `(v << 1) + (p & 1)` |
| CC26 | `(p & 192) + (v >> 1)` |

The dial, step keys and Revert use the same 64 positions. For rate `r`, the editor displays `round(100 × r / 63)` percent and sends `round(127 × r / 63)` on CC26. A type-only edit or undo carries the current upper five rate bits in CC12. When both change, Revert sends CC12 before CC26. A full parameter report overrides the projection.

### Identity and route qualification

The [wired check](../lib/midi/wired_check.dart) first requires driver handoff and a solicited edit-buffer report from the selected port. Its separate universal inquiry is `F0 7E 7F 06 01 F7`. On the measured GM40 the reply was `F0 7E 00 06 02 00 20 44 10 00 09 00 31 2E 31 36 F7`. This identifies manufacturer 00 20 44, family 10 00, member 09 00 and firmware 1.16. The four version bytes need not be printable. Qualification uses the model discriminator, not a firmware allowlist. The reply lacks a serial number and challenge token.

The transport requires both inquiry delivery and a matching reply. It allows eight seconds for the panel stage and three for identity. An unsolicited identity is insufficient. [Wired session tests](../test/wired_session_test.dart) cover a single recheck on the same eligible port when MIDI setup changes during startup or after identification. If recovery retains an unsent draft, writes stay blocked until the user explicitly adopts the panel. Missing panels are retried on the selected wired route. An identity mismatch or identity timeout requires manual review. A recheck never restores Live permission.

Other model IDs and command 44 are outside this codec.

## Stored and live data

Slot ss is zero-based. Display it as ss + 1, or bank 1–32 and button A–D.
An edit-buffer reply uses `7F 7F nn`. Two independent editors interpret
zero-based byte 12 (`nn`) as the startup preset. See [fredzo’s receiver](https://github.com/fredzo/Hughes-KettnerRemote/blob/e3cc8535f6580f92db546e56bc423d550449660d/Hughes%26KettnerRemote/lua/onMidiMessage.lua#L363-L384)
and [GM40Remote’s first sync](https://github.com/altern67/GM40Remote/blob/e6bac8c487598be319e3f8f6e140e5caa0788aa3/mainwindow.cpp#L803-L816).
A supervised recall of 24B on firmware 1.16 returned 93 before and after restart. Other addresses and firmware need independent checks. A modified tone can differ from every
stored record. Identical records can occupy multiple slots. Neither a tone
comparison nor repeated equal addresses establish which program was recalled.

OpenMeister displays this hint only after a requested panel and successful
model identification. A conflicting unsolicited panel clears the hint. A requested panel with a different address clears the previously known slot. Choose a destination explicitly before storing.
Program announcements and explicit previews take precedence. [Compare](editor.md#compare-presets) can use the hint to read one stored reference. The hint can also anchor an explicit [panel step](editor.md#browse-banks-and-presets). The hint never
sets the active slot, updates a stored record or selects a write target.
See [measurements and limits](verification.md#startup-preset-address).

Program Change can **store** when the physical
STORE switch is armed, so exclude Program Change even for preview during
read-only operation. For a [panel or list recall](commands.md#output-checks), the app checks the requested slot against two solicited panels, compares all 32 tone bytes and checks status again. Power Soak checks one requested panel for the same address as the verified tone and the requested sector in bits 4–6 of byte 31. The app allows 200 ms for echoes before the first panel query. This delay is an implementation choice. The minimum interval has not been measured. [On firmware 1.16](verification.md#wired-recall-and-power-soak) CC30 values 62 and 93 produced parameter replies of 64 and 95 respectively. The app accepts same-sector feedback before requesting the first panel. Once that request goes out, even a matching repeat program announcement interrupts verification.

A Program Change echo can be followed by a stored record (`00 00 nn`). With global EQ enabled, that record's Resonance and Presence differed from the [requested live values](verification.md#global-eq-across-recalls). Read the edit buffer (`7F 7F nn`) to check the sounding settings. Compare the native pairs at offsets 10–11 and 12–13 before converting to seven-bit CC values.

Offsets below are relative to a record. For a single preset add 13, for a
bank add 10 + 32 × ss. Each of the first 13 pairs is high × 128 + low,
with observed range 0–255. Controller IDs are decimal.

| Offsets | IDs in wire order | Values |
| --- | --- | --- |
| 0–9 | 56, 21, 22, 57, 23 | Gain, bass, mid, volume, treble |
| 10–15 | 24, 25, 29 | Resonance, presence, reverb |
| 16–21 | 28, 4, 27 | Delay level, time, feedback |
| 22–25 | 1, 12 | Modulation intensity, combined type and rate |
| 26–29 | Unknown | Preserve verbatim |
| 30 | 63 | Noise gate bit 0. Preserve bits 1–6. |
| 31 | 31, 64, 55, 30 | Channel bits 0–1, boost bit 2, loop bit 3, soak bits 4–6 |

Channel ordinals are Clean, Crunch, Lead, Ultra. Soak ordinals are silent,
1 W, 5 W, 20 W and 40 W. Ordinals 5–7 are unrecognized and fail validation.
GmPreset uses fredzo's canonical selector values (channel index × 42, soak
index × 31, switch × 127). Individual live soak messages in the firmware
1.16 notes report 0, 32, 64, 95, 127. Normalize live selectors before
constructing a preset. Preserve original records to avoid losing low bits
or reserved data when converting from seven-bit CCs. GmPreset.fromValues
accepts the original as base for that purpose. Keep preset names, library
order and effects bypass states outside this record.

Controller 12 encodes type in the upper two of eight bits and speed in
the remaining six. The published hardware notes report channel-dependent
gain, EQ, volume, presence, resonance and boost, with effects shared.
The notes also report delay CC4 plus CC36 with its upper bit carrying a
fine step from the footswitch, and no response to some unchanged settings.
An absent echo alone cannot establish a failed command.

## Official app and wire behavior

[GM40Remote 1.1.1](research.md#installed-app-inspection) queues identity, settings and the edit buffer in `GM40Access.sendInitialRequests`. The app’s 50 ms queue timer is not an amplifier response deadline. The firmware path expects identity member `09 00`. The ordinary manufacturer-specific reply uses endpoint `0A`.

- The official parameter builder uses SysEx `04`. Its internal Store command uses parameter 16 and MIDI Learn uses parameter 80. These are separate from the [reported incoming CC numbers](parameters.md). Keep the Store safety check and never emit either internal command to discover behavior.
- The official preset transfer uses an addressed `40` record and advances on `4F` status `7F`. The app’s factory-bank path is separate from a normal user-bank read. Only the [catalogue action](libraries.md#read-factory-presets) requests factory data.
- The official single-parameter sender has an additional footswitch path for sound channel, modulation, delay and boost. During preset transfer, separate ignore flags can suppress modulation, delay and reverb switch feedback. The shared reset timer is 500 ms. This is a property of the app, not a device timing requirement. No FSM-432 trace has confirmed the routing. OpenMeister does not copy that traffic or discard incoming controls based only on a timer.
- The official app treats a preset level, a knob gesture and a bypass flag differently. OpenMeister uses the [editor rules](research.md#editor-behavior-from-this-build) for gestures. An incoming level report is never a request to transmit a bypass command.

## Official MIDI field inspection

Static observations from [GM40Remote 1.1.1 (25022702)](research.md#installed-app-inspection). Addresses are from the installed ARM64 executable. A message builder establishes app behavior. Hardware acceptance requires a separate measurement.

- `getPresetDumpParametersFromData:` at `0x10000c260` skips offsets 26–29. The single-preset builder at `0x10000b2c8` initializes those bytes to zero. Offset 30 carries only bit 7 of the combined channel value in its low bit (Noise Gate). No other bits there have an assigned control in the inspected codec. Preserve the original bytes on round trips.
- `midiControllerMap` and `midiKeyMap` contain no entry for 36. Delay uses field 4. Modulation type and rate share field 12. The app maps Store to 16 and MIDI Learn to 80. These are native parameter IDs, distinct from standard MIDI CC assignments.
- `sendPresetChange:` at `0x10002e714` pairs Program Change with a SysEx `04` message for decimal field 90 carrying the preset number. It uses the FSM message builder (family member bytes `00 05`). This does not establish a second recall command for the amp.
- `appMsgFactoryPresetRequest` at `0x10000a77c` constructs command `11` hex. The dictionary decoder expects a 4,096-byte payload for `51` hex and labels it as factory presets. The normal user bank uses `01` and `41`. [Wired checks](verification.md#factory-bank-and-native-controls) confirmed the separate reply on firmware 1.16.

An offline check of 53 private source files found 89 valid full-bank replies (one distinct bank) and 168 single-record replies. All 11,560 record occurrences (124 distinct records) had zeros at 26–29 and in bits 1–6 of byte 30. The sample included repeated reads of one amp. It cannot establish what other firmware uses these bits for. None of the 86 native parameter replies contained an unrecognized field.

## Configuration candidates

See [setup editing](settings.md) for the published long fixture, strict bit
masks, field-preservation rules and why compact editing stays offline.

The wired GM40 returned four payload bytes. Byte 0 contains the zero-based receive channel in the low nibble and Omni in bit 4. Changes to both were read back. Isolated switch experiments established byte 1 bits 0–3 in order as **global mute, modulation bypass, delay bypass and reverb bypass**. This differs from the order assumed in fredzo's editor. Channel and Omni changes preserve byte 2 and send zero in the status byte. Separate [wired checks](verification.md#december-30-wired-follow-up) read back changes to byte 2 bits 2 and 5 for Global EQ and Global Power Soak. The [speaker-jack observation](verification.md#display-and-midi-settings) supports byte 3 bit 0 on one amp. It cannot identify wattage or confirm the load. The [native controls check](verification.md#factory-bank-and-native-controls) observed Learn and modified changes. FX Access remains provisional.

The two-byte altern67 interpretation uses inverted bits 0 and 1 of byte 0 for global soak and EQ. Byte 1 bits 0–3 mute global output, delay, reverb and modulation respectively. Its receiver accepts longer packets, so the short form may be an editor assumption. Never derive a short report by truncating a long one.

## Transfer and timing evidence

Fredzo requests the edit buffer after system configuration. Its bulk
download expects one bank frame. For uploads it waits for an ACK before
advancing, retrying NAKs. The altern67 editor allows four seconds for a
bank and one second per restore ACK. Its notes describe roughly 20 ms
parameter echoes with 150 ms filtering. These are external observations
or implementation choices. A 4108-byte bank alone takes about 1.315 s at
31,250 baud with ten bits per byte. Interfaces can split, duplicate,
truncate or discard long transfers.

Capture raw traffic and timestamps privately, label interface, firmware,
direction and action, and compare two independent reads before trusting a
backup. Retain previous backups. Never infer backup integrity from the
seven-bit check alone. Distinguish a full bank from volatile settings.
The guarded transfer requires explicit target selection, protection
against stale ACKs and independent readback. It stops on ambiguity and
never retries automatically. An unsolicited state report proves no write.

### Wired GM40 measurements

On one macOS USB MIDI pair, all 128 individual requests returned the
addressed record exactly. The measured minimum, median and maximum times
were 22.387, 23.961 and 39.820 ms including host processing. These are
measurements on one setup, not timing requirements.

A user-confirmed Reverb sweep produced 19 amp-origin command 04 reports
for decimal ID 29. Its last high/low pair matched offsets 14–15 of a fresh
edit record. Only the low byte and checksum differed in the panel frame.
Configuration payload byte 3 gained bit 1. This observation is consistent
with a modified flag. It does not establish the meaning of other bits.

Two one-step native Reverb writes in opposite directions produced matching
reports and edit-buffer values. A separate Live controller test received an
identical CC after 11.854 ms and the native parameter report after 117.763 ms.
The observed native value was twice the CC at this one point. No universal
conversion rule follows. Treat an echo as insufficient proof of application.
The original native value was restored and checked by an independent read.

The initial pair of stored-record writes used command 40 at zero-based address 127.
The checked ACKs had command 4F and status 7F. They arrived 38.183 and
36.592 ms after the respective send timestamps. All measurements include
host-side overhead. The project has no physical evidence for the bare ACK,
power-cycle persistence or interrupted write recovery.

## Offline transfer rehearsal

[RestorePlan](../lib/protocol/restore.dart) stages a single slot or all 128
records against a frozen simulator snapshot. It encodes and decodes a
47-byte destination frame, waits in virtual time for a synthetic ACK, then
requests the slot and compares the address and all 32 bytes of the simulated
reply. Only a complete match advances. The [failure tests](../test/restore_test.dart)
inject NAKs, missing ACKs, an unrelated slot reply and a changed reserved
byte with a valid checksum.

One second for the ACK deadline and three retries come from the altern67
editor. This simulator retries only explicit NAKs. A timeout is ambiguous
and aborts immediately at the deadline. A full successful synthetic cycle
models 128 × (47 + 13 + 15 + 47) bytes at 320 µs per byte, about 5.0 s,
excluding processing, USB packet scheduling and wireless latency. It runs
without sleeping or binding a transport. Its checked ACK length and
readback after each write are simulation choices. An ACK carries no slot
or transaction ID, so stale ACKs cannot be distinguished by the ACK alone.
Only the simulator guarantees an all-or-nothing bank update.

## Asynchronous store and restore

[BankTransfer](../lib/protocol/transfer.dart) is separate from the offline
rehearsal above. It accepts injected I/O and an approval/connection guard.
The unit tests use an in-memory endpoint. On one wired GM40, the production
transfer engine wrote and restored slot 128 through a restricted test driver.
Each write received a checked 13-byte ACK, a matching addressed readback
and a matching bank. The [offline replay](command-replay.md#store-and-restore-replay) checks these
observations. There is no official app traffic evidence. Neither
editor establishes the behavior of every firmware. The published firmware
1.16 observations document a different STORE-plus-Program-Change workflow
and do not confirm this SysEx write sequence.

A separate [full bank restore](verification.md#full-bank-restore) verified all 128 changed destinations with unchanged stored power levels and two identical final bank reads. The [wired Store tests](../test/wired_store_policy_test.dart) use an injected driver for multi-slot and fault coverage. Physical permits require two matching bank reads on the route, a fresh bank preflight, the addressed baseline and unchanged opaque bits at every changed destination. The addressed preset contains the reviewed source Power Soak level. It needs no CC30 or global settings write. The transport requires a checked 13-byte ACK and addressed verification. The generic decoder also understands the bare 12-byte variant for offline work.

The entry point freezes two complete validated bank reports, compares all
32 bytes per slot and creates one ascending list of changed destinations.
A single-slot plan takes only the corresponding target index. Other slots
keep their exact original records. An empty diff needs no write permit.
The caller must preserve a verified backup and obtain separate authorization
for the exact route and affected slots before executing.

1. Save the plan. Request a fresh full bank and compare with the baseline.
2. For each changed slot, request its stored version first. Abort on any
   difference from the baseline. Persist the destination as uncertain
   before handing its one approved frame to the driver.
3. Await the amp's ACK. Re-read the exact stored slot. Compare every byte
   including reserved data. Only then add that slot to the verified prefix
   and persist the updated checkpoint.
4. Read the complete bank again. Compare every slot to the frozen effective
   target, including untouched slots. Save completion only after a match.

The default eight-second deadline applies to each driver handoff plus
response, and separately to each durable checkpoint. It follows the local
session timeout and is provisional. The receiver is armed before handoff
for synchronous replies. The transfer engine ignores host echoes, but unexpected traffic can invalidate the wired transport’s evidence. Unexpected bank, preset
or ACK replies, malformed GM40 replies, STORE arming, revoked approval,
cancellation, NAK or timeout stop the run. There are **zero write retries**.
A late ACK alone cannot advance a slot without independent readback. The
protocol lacks transaction IDs, so no software guard can eliminate all
races with delayed matching replies or concurrent external controllers.

### Interrupted transfer recovery

[TransferJournal](../lib/storage/transfer_journal.dart) stores an immutable
snapshot pair and a separate replace-if-unchanged checkpoint per attempt
under the local `transfers` namespace. Native storage uses app support files
and the web uses IndexedDB. Preserve independent exported backups. Browser
storage can be cleared. Each record has a SHA-256 integrity check and each
checkpoint binds the snapshot pair's hashes and unique attempt ID. Neither
hashes nor a matching port label establish device identity.

**Stop transfer** prevents future writes once cancellation is observed.
A driver may still complete a handoff. No automatic rollback occurs.
Once the complete bank matches the target, a late cancellation cannot undo that verified result. If the final journal update fails, history may still show an interruption. Compare a fresh read before considering another transfer.
The last durable checkpoint may conservatively show an uncertain slot when
a crash happened immediately before handoff. If progress is corrupt, the
separate snapshot pair remains available and all slots require inspection.

Verify the attached amp before choosing **Transfer history**. A fresh read
classifies planned slots as applied or unchanged by exact comparison with
the saved target and original. Differences from both, including changes
outside the plan, are conflicts. These labels describe present bytes.
They cannot prove which device made a change. Review the protected backup
in Library before authorizing any new operation.

### Repeatable checks

`flutter test test/transfer_test.dart test/transfer_journal_test.dart`
exercises all 128 destinations, synchronous and delayed replies, both ACK
variants, duplicate ACKs, cancellation during driver handoff, stale routing,
mismatched records, final bank drift, recovery after restart, concurrent
storage edits and damaged records. The native journal tests use temporary
directories. They do not exercise IndexedDB or persistent storage on a
physical device.

For Chrome run
`flutter test --platform chrome test/browser/transfer_journal.dart test/transfer_test.dart`.
An earlier loopback run passed 20 browser checks. The IndexedDB fixture opened new
journal objects at one origin and recovered an interrupted slot alongside
a completed attempt. It did not restart Chrome or open a MIDI device.
