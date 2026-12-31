# Read-only macOS amplifier probe

The default four-read Flutter host runs without the editor UI. It uses the local debug build's Darwin MIDI plugin for wired ports. For WMI-1 it opens a single TCP connection to the supplied address. It sends only read requests, with no retry, heartbeat, automatic bridge discovery or reconnection.

## Private capture location

The probe writes under `probe/` in the [private research root](research.md#local-research-root). The examples below use the default `.research`. To choose another parent directory, set `OPENMEISTER_RESEARCH` to its absolute path before launch. Each capture creates a fresh subdirectory. Keep an external root outside all source exports and backups intended for distribution.

## Inventory

From the checkout root on macOS with Flutter and Xcode available, prepare the plugin once and rerun the inventory after any route change.

```sh
flutter pub get --enforce-lockfile
flutter build macos --debug
tool/probe/check.sh --list
```

The final JSON array lists device names, opaque IDs and directions from the computer's perspective. Inventory does not open a port or send MIDI. An available interface does not establish which amplifier is attached. The temporary host uses debug Flutter and can print engine logs before the JSON.

## Capture a selected route

Choose only an explicitly identified route connected to a GrandMeister Deluxe 40. Keep external controllers idle and close competing MIDI clients. Verify the amplifier's own setup before querying. The three request types below returned valid replies on [one wired GM40](verification.md#wired-deluxe-40-read-test-december-29-2026). That check did not test a WMI-1. Supplying valid route arguments starts the selected read test immediately.

Use both exact names and IDs from the inventory, including both directions for a single duplex port. Mismatches fail without sending. The variables below must be set to your actual selections.

```sh
tool/probe/check.sh --input "$INPUT_NAME" --input-id "$INPUT_ID" \
  --output "$OUTPUT_NAME" --output-id "$OUTPUT_ID"
```

For a wireless bridge, set `WMI_HOST` to the exact host on the selected network. The default port is 1470. Append `--wmi-port` and a numeric port only if needed.

```sh
tool/probe/check.sh --wmi-host "$WMI_HOST"
```

## Evidence and recovery

A standard read creates `.research/probe/run-*/` by default. Git ignores this directory. Captures may contain device IDs, addresses and personal presets. Keep them private. The shell sets umask 077. Keep original captures unchanged.

| Step | Request | Accepted reply |
| --- | --- | --- |
| config | Configuration | Configuration report |
| panel | Edit buffer | Preset report with edit-buffer address |
| bank1 | Bank | Valid 4,108-byte frame containing all 128 slots |
| bank2 | Bank | Another valid complete bank |

The reader checks the [GM40 protocol](protocol.md) for each complete message. A reply deadline of eight seconds follows driver handoff. The requests are sequential. A missing reply leaves its step incomplete and the probe continues to the next step. Delivery errors and input closure stop the sequence. Some bridges may delay feedback without a heartbeat. A missing reply alone cannot identify the cause.

- `STEP-request.syx` holds the request prepared before dispatch. Its presence does not prove delivery. `STEP.syx` holds the first matching reply received during that step. Only use reply files when evaluating reported state.
- Complete H&K SysEx messages received while waiting, including echoes, unrelated reports and malformed frames, are retained separately as `rx-*.syx`. The probe does not capture other manufacturers, CC traffic or unassembled fragments. A missing file cannot prove that no bytes arrived.
- `report.json` records version, checkout revision, target, UTC start, elapsed microseconds, per-step outcomes and SHA-256 digests. Request-relative times include scheduling, parser and capture overhead. They are not amplifier-only latency.
- `identicalBanks` is true for exact byte equality, false for two valid but differing captures and null for fewer than two valid captures. The protocol lacks transaction IDs. Delayed duplicate replies cannot be distinguished conclusively. Equal captures alone do not verify physical restoration.
- Exit 0 indicates successful inventory or all four matching replies with identical bank data. Exit 2 indicates an incomplete or inconsistent run. Setup or thrown driver errors exit 1. Treat missing reports or failed checksums as incomplete evidence.

Verify integrity inside the capture directory before any further analysis.

```sh
shasum -a 256 -c SHA256SUMS
```

## Offline verification

```sh
flutter test tool/probe/probe_test.dart
(umask 077 && flutter test --dart-define=PROBE_FIXTURE=true tool/probe/probe_test.dart)
```

The optional fixture test retains a clearly labeled `.research/probe/synthetic-*/` capture using an in-memory driver. Tests cover exact route selection, missing and malformed data, mismatches, driver failure and fragmented WMI input. These tests open no physical interface or network socket. The wired probe has also been exercised on one physical Deluxe 40.

Use the [offline analyzer](probe-analysis.md) to verify the timeline, compare both banks and export a redacted JSON report without opening a MIDI route.

## Wired workstation and passive monitor

The separate `--workstation` option uses the production Workstation, MidiTransport, AmpSession and on-disk Catalog. It runs headlessly in a fresh private catalog. No editor window, user catalog or wireless endpoint participates. Select the verified GM40 port pair after the inventory step.

```sh
tool/probe/check.sh --workstation 0 --input "$INPUT_NAME" --input-id "$INPUT_ID" \
  --output "$OUTPUT_NAME" --output-id "$OUTPUT_ID"
```

The option takes a duration in seconds. Zero ends immediately after verification. Up to 1,800 seconds adds passive observation. A second allowlist at the driver accepts only whole-bank, edit buffer and configuration requests. The expected sequence is panel, config, bank twice, software disconnect, reopen, panel, bank and config. The physical cable stays connected. The saved protected copy must match both responses after a catalog restart, and the post-reconnect bank must match too. Firmware identity, physical hotplug behavior and active program number are outside this check.

The host records private incoming frames and observed raw edit changes under `.research/probe/workstation-*/`. Create an empty file named `STOP` in that session's directory to finish a passive observation early. Close a session before running another probe. A zero control count means no changes were observed. The monitor will never invoke Live or request a program change. Verify the manifest before using the results. The separate four-read analyzer expects a regular probe directory.

Version 2 of the workstation report adds the UTC start, requested observation time, elapsed time at the transition to passive monitoring, port open count, whether a faceplate was requested and a completion flag. Require `complete: true` and verify all hashes. Earlier captures lack this flag and require separate evidence that the process finished successfully. A manifest can also exist after failure. The driver now enforces the seven reads in the listed order, rejects an eighth and permanently closes its output and reconnect gate before rendering.

## Check every stored address

After a successful paired capture, keep the connected Deluxe 40 idle and supply the same exact wired port selection. This command starts its reads immediately.

```sh
tool/probe/check.sh --check-slots --input "$INPUT_NAME" --input-id "$INPUT_ID" \
  --output "$OUTPUT_NAME" --output-id "$OUTPUT_ID"
```

The isolated reader requests configuration, edit buffer and full bank, then reads slot 128 using the stored-address read opcode. It checks the address, all 32 record bytes, panel and configuration before proceeding with slots 1–127. It verifies the final bank, panel and configuration again. No Program Change, CC, amplifier write or retry is used. The first conflicting or invalid reply, route change or timeout ends the pass. A stable run issues 136 requests. The private `slots-*` folder holds a transcript with timings, two full bank files and a manifest. Addressed replies never reach the interactive session as sounding program changes.

## Read-only display

`tool/probe/check.sh --preview` exercises the monitor with a synthetic amp and no physical route. To render a real amp, use `--faceplate` in place of `--workstation` above. Once the same backup and reconnect checks pass, the output gate closes. A temporary native macOS window renders the production Remote widget with focus and pointer input disabled. The tool checks the editor values against the session, saves a private frame and listens for external changes for the specified duration. It never saves to the regular app library. Closing the diagnostic window immediately terminates the process and can leave incomplete logs. Use the STOP file for an orderly early exit.

Use `flutter test --no-pub tool/probe/*_test.dart` for in-memory tests. See [UI replay](probe-analysis.md#editor-replay) for the independent gesture and backup checks.
