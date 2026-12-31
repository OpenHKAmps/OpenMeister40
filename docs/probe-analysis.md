# Analyze a saved probe capture offline

The [analyzer](../tool/analyze_probe.dart) reads one version 1
[probe capture](probe.md). It never opens a MIDI port, contacts a WMI
bridge or replays traffic. Run from the project root after resolving
dependencies. Set `CAPTURE` to an existing capture directory.

```sh
dart tool/analyze_probe.dart "$CAPTURE"
dart tool/analyze_probe.dart "$CAPTURE" --output "${OPENMEISTER_RESEARCH:-.research}/summary.json"
```

Standard output contains a JSON summary unless a new output file is
requested. The destination's parent directory must already exist outside the original capture directory.
Existing files are never intentionally replaced. No report is published.

Add `--details` to show original and changed numeric values on standard
error. Keep these diagnostics private. Avoid merging standard error into
a report. The option leaves exported JSON unchanged.

| Exit | Interpretation |
| --- | --- |
| 0 | Four matching replies, two identical banks, no reported probe failure |
| 2 | Consistent evidence of an incomplete run, failure or differing banks |
| 1 | Invalid evidence, read error or inability to create the requested file |
| 64 | Invalid command line |

## Reading the report

* **verifiedFiles** counts the probe report and captured frames checked
  against SHA256SUMS. The analyzer also checks each embedded frame digest,
  event pairing, order, timing, frame classification and reported outcome.
  A checksum detects mismatched content. A party changing all files and
  recomputing their hashes could create a consistent replacement.
* **declaredSynthetic** reflects the probe's synthetic label. A false
  value provides no proof of physical equipment or official app traffic.
* **steps** groups configuration, panel and two bank requests. Each entry
  includes echo, invalid and unrelated counts. When available, replyUs
  measures capture-side elapsed microseconds since request dispatch and
  replyBytes includes framing. Timing includes local processing overhead.
* **incomingFrames** groups valid reports and echoed host traffic by
  direction and type. Classifications use [the project codec](protocol.md).
  A compact or extended configuration label describes its length only.
* **identicalBanks** is null when fewer than two complete replies exist.
  **slotChanges** is then null too. An empty list means both replies were
  present and equal. Two replies can include delayed duplicates because
  this wire protocol has no transaction ID.
* Each changed slot is one-based. Controllers are decimal IDs of differing
  decoded fields. Reserved offsets 26–29 and bits 1–6 at offset 30 are
  compared separately, so changes outside the known tone model are visible.

The JSON excludes raw messages, controller values, absolute timestamps,
source paths, port names, network addresses, platform metadata, bank
digests and failure text. It still describes the timing and location of
changes. Review before sharing. Keep the original private evidence intact.

## Verification

Run `flutter test test/probe_analysis_test.dart`. The in-memory tests use
the actual probe writer and synthetic amp. They check changed records,
missing and malformed input, report tampering, manifest duplication,
unlisted files, path traversal and redaction. The link test uses Unix
symlinks and is skipped on Windows.

A local synthetic probe directory yielded 13 verified files, four host
echoes, four valid replies and two identical 4,108-byte banks. CLI checks
also rejected an existing output path and a destination inside the capture.
No physical timing or hardware compatibility follows from these checks.

## Compare two raw reports without a probe directory

For two unmodified Deluxe 40 bank replies, specify `gm40` explicitly. Each input must be one 4,108-byte SysEx report including framing. This offline tool has no MIDI or network client. Never edit model bytes to make a file pass.

```sh
dart tool/compare_banks.dart gm40 first.syx second.syx
```

The JSON lists both SHA-256 hashes, one-based differing slots, zero-based record byte offsets and changed controller IDs. A changed byte may have no known controller. Preserve both files in that case. Exit 0 means the reports match byte for byte, 2 means valid reports differ, 1 means invalid input or read failure and 64 means incorrect invocation. A match alone cannot establish provenance, independent acquisition or a successful restore. Keep captures and reports private.

## Rehearse restore and recovery offline

Set `CAPTURE` to a private version 1 GM40 probe directory. With Flutter dependencies already installed, run

```sh
OPENMEISTER_PROBE="$CAPTURE" flutter test --no-pub tool/rehearse_probe_test.dart
```

The test skips without an explicit path. It requires a complete capture and two identical bank replies. The analyzer returns immutable copies of the exact verified bytes. No MIDI driver, application storage or network service participates in the rehearsal.

The test rebuilds config, panel and bank reports. Presets pass through the seven-bit control model with their full-resolution originals retained. Gain changes in memory exercise one destination, five spread across the bank and all 128. Every plan checks individual records and a final bank. A separate transfer restores the original. For the interruption case the simulator applies the 64th write and stops before returning its ACK. A fresh bank shows 64 applied, 64 unchanged and no conflicts. Only then does the test construct a rollback covering the 64 changed records. The ACKs, writes, single-slot reads and recovery are simulations.

### Observed GM40 read timing

One private read-only capture passed all nine manifest checks, embedded hashes, request matching, frame validation and event ordering. Four matching replies were recorded without additional classified incoming frames. Times run from the probe's pre-send timestamp to receipt of a complete matching message, including host and transport overhead.

| Read | Reply bytes | Elapsed ms |
| --- | ---: | ---: |
| Extended configuration | 16 | 12.504 |
| Edit buffer | 47 | 63.014 |
| Bank, first request | 4,108 | 1,371.396 |
| Bank, second request | 4,108 | 1,337.316 |

Both banks matched byte for byte. Rebuilding all reports reproduced the original frames. No bits outside the candidate extended setup masks were set. The edit buffer and every bank record had clear offsets 26–29 and clear bits 1–6 at offset 30. A separate [synthetic test](../test/simulated_reserved_test.dart) sets these fields and checks that simulator panel readback and destination storage retain them.

This single observation supports the read framing and checksum for these replies. It cannot identify the meaning of reserved bits, establish worst-case timing, validate knob mappings against physical settings or verify writes and rollback on an amplifier. No raw captures, route names, digests or preset values are included here.

## Editor replay

Use the [widget rehearsal](../tool/rehearse_probe_ui_test.dart) with a synthetic sweep or a version 1 four-read probe containing matching bank replies. It uses a fake driver and temporary catalog. It checks display changes, backup persistence and recovery without accessing hardware.

```sh
flutter test --no-pub tool/rehearse_probe_ui_test.dart --plain-name 'Synthetic external'
```

Set `CAPTURE` to the original four-read probe directory. To include a recorded Reverb sweep, use the second command below. Set `WORKSTATION_CAPTURE` to the passive workstation session and `AFTER_SWEEP_CAPTURE` to the final four-read probe from that experiment. The final probe adds a check against the resulting panel state. Omit the entire `OPENMEISTER_FINAL_PROBE` line if that capture is unavailable.

```sh
OPENMEISTER_PROBE="$CAPTURE" flutter test --no-pub --concurrency=1 tool/rehearse_probe_ui_test.dart
```

```sh
OPENMEISTER_PROBE="$CAPTURE" \
OPENMEISTER_FACEPLATE="$WORKSTATION_CAPTURE" \
OPENMEISTER_FINAL_PROBE="$AFTER_SWEEP_CAPTURE" \
flutter test --no-pub --concurrency=1 tool/rehearse_probe_ui_test.dart
```

The recorded run covered 19 Reverb reports in the original capture format. It cannot establish native timing, audible bypass or physical write behavior.
