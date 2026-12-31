# Deluxe 40 backup and library fidelity

**Keep the original SysEx report for exact recovery.** A protected backup in
OpenMeister can contain both that report and a corresponding library. An
ordinary APP backup retains the library alone unless the active source already
contains the report. The panel edit buffer and global configuration are
separate reports. A bank file does not back them up.

| Export | Preserved | Limits |
|---|---|---|
| **Export SysEx** (`.syx`) | Original full bank report, including unknown bits, framing and checksum | Available only for a retained report. No APP names, authors or active selection. |
| **Export** (`.gm40memory`) | Known settings for all 128 presets, names, authors, saved active index and archive read-only flag | No raw frame, opaque device bytes or local backup status. Reimported copies can be writable. |
| **Select → Export** | One `.gm40memory` for each saved library, including protected ones | [Multiple exports](preset-manager.md#export-or-delete-a-selection) use a ZIP on desktop and web. Use **Export SysEx** separately for original reports. |
| `.gm40` | All 128 sets of known raw values and supported text labels | No archive precision beyond device steps, selection, lock or reserved bytes. Unnamed slots acquire generated labels. |
| `.gmp` | One preset's known values and supported text labels | Imports into the first slot of a new APP memory. |

The [catalog](../lib/storage/catalog.dart) copies and freezes incoming report
bytes. Each paired record must be a protected, complete GM40 bank response.
The catalog compares every slot's known raw fields with the archive on
creation and on reload. A valid record digest alone cannot establish that
these two representations agree. An unreadable record stays on disk and
produces a warning. Other readable memories remain available even if one
file contains invalid UTF-8. These checks cannot prove who generated an input.

## Which backup does Compare use?

On reconnection, AMP Compare uses the latest explicit AMP backup for that
route. A physical backup requires two matching bank reads. The simulator
has its own route. Capture time and route are recorded separately from the
title. APP copies, imported reports, automatic pre-write backups and older
records without capture metadata cannot replace the comparison baseline.
Those records remain available in Library.

## After a transfer

An unreadable progress file leaves intact before and target snapshots
available. Compare all slots against a fresh read before deciding what to do.
The app cannot use an unreadable snapshot for recovery.

Once the full bank matches the target, pressing **Stop transfer** during the
final history update cannot undo that result. If the app reports that all
128 slots match but history could not be updated, the journal may still
show an interruption. **Do not repeat the transfer to update history.**

## Offline rehearsal

With dependencies already installed, run the synthetic tests from the checkout.

```sh
flutter test --no-pub test/backup_fidelity_test.dart test/catalog_recovery_test.dart test/transfer_journal_test.dart
```

To check one private [probe run](probe.md), set the directory for this
invocation only. The test uses a fresh temporary native catalog and journal
root and removes the temporary directory in teardown. It does not use the
installed application's storage, a device driver or a wireless endpoint.

```sh
OPENMEISTER_PROBE="/path/to/complete/run" flutter test --no-pub tool/rehearse_backup_test.dart
```

The [rehearsal](../tool/rehearse_backup_test.dart) uses the analyzer's
manifest-verified in-memory replies. It requires a complete timeline and two
matching bank responses. It exercises the same document encoders and decoders
as the picker and share actions. Comparisons report success or failure without
printing captured preset values or device identifiers.

## Evidence on December 29, 2026

The offline rehearsal passed on the paired wired Deluxe 40 capture described
in [verification](verification.md). The catalog reopened with the protected
backup selected, refused editing and deletion, and retained a second protected
copy. Raw exports written to temporary storage and reimported matched the
original 4,108 bytes exactly. All 128 APP recalls and both bank conversions
retained every decoded control. The final slot also passed single-preset
interchange. A metadata edit, APP Store, APP backup, reopen, one-knob edit
and recoverable deletion left the raw backups intact. The APP recovery
record retained the one change. The workstation reported zero MIDI messages.

Synthetic records with deliberately nonzero reserved fields confirm that
rebuilding a standalone bank from APP values can change bytes. Using the
original record as a base preserves those fields. The [archive audit](libraries.md)
describes additional precision limits for manufacturer files. The 13 pinned
artist files also passed the separate offline simulator rehearsal. None of
these checks demonstrates acceptance of an exported file by the official iPad
app, operating-system share delivery, the correctness of every parameter's
physical interpretation, or a hardware restore.

A [separate wired test](verification.md#full-bank-restore) changed and restored all 128 presets on one Deluxe 40. Two fresh reads matched the original bank. Persistence across a power cycle remains unverified.
