# Replay the Deluxe 40 command suite offline

Set the [local research root](research.md#local-research-root) with `OPENMEISTER_RESEARCH` or use the default `.research`. From the project root, with dependencies already installed, point these three arguments at the private command capture directory, its original four-read probe and the four-read probe recorded **between** the interrupted mute inspection and its recovery.

```sh
COMMAND_CAPTURE_ROOT="${OPENMEISTER_RESEARCH:-.research}/command-verification"
dart tool/verify_commands.dart "$COMMAND_CAPTURE_ROOT" "$BASELINE_PROBE" "$RELIEF_PROBE"
```

The [verifier](../tool/verify_commands.dart) reads files only. It runs the existing Dart analyzers in process. No app, plugin, MIDI route or network connection is opened. The JSON summary excludes paths, identifiers, raw frames, preset values and hashes. For a three-directory run, exit 0 means the recorded observations met the expected profiles. The separate `--help` option exits successfully without checking evidence. Exit 1 indicates missing, malformed or conflicting evidence. Exit 64 indicates an argument error.

The suite checks these `physical-` folders under the command root.

- `tone`, `eq`, `effects`, `binary` and `newlive` cover 22 control cycles with ordered echoes, native feedback and readbacks.
- `bypasstwo`, `mute`, `voice`, `lead`, `ultra`, `gaintest`, `checkedmute`, `identity`, `receiver`, `omni` and `audition` run their respective performance profiles.
- `pedals` requires `volback`. `relief` requires the intermediate probe and `unmute`. Neither interrupted recording alone can establish recovery.

The verified series had 58 matching command-session bank replies. Panel and configuration comparisons span the paired recoveries. The summary identifies experiments whose modified flag differed at the end. Aborted preliminary attempts, unrelated folders and simulations are outside this inventory.

Include at least one `read-detector-*` directory. Each must contain `SHA256SUMS` and `wire.jsonl`. The verifier ignores the optional `memories` directory and rejects other entries. Each log must contain two passes. Each pass requires a matching panel, a GM40 firmware 1.16 identity reply, matching settings and two exact bank replies. One additional panel query is allowed before each identity request. The saved run had one such recheck on the first pass.

SHA-256 manifests detect changes against recorded digests. They are not digital signatures. The wire log contains no disconnect marker or permission state. Two matching read sequences support the reconnection observation but cannot establish physical disconnection, permission revocation, sound or persistence.

Run the synthetic checks independently of private evidence.

```sh
flutter test --no-pub test/verify_commands_test.dart test/analyze_controls_test.dart test/analyze_performance_test.dart test/probe_analysis_test.dart
```

## Store and restore replay

Run the synthetic cases first. The optional environment variables select separate capture directories from two supervised slot 128 experiments. Neither test opens a MIDI port.

### Transfer engine

```sh
flutter test --no-pub tool/rehearse_store_test.dart
OPENMEISTER_STORE_REPLAY="$TRANSFER_CAPTURE" flutter test --no-pub tool/rehearse_store_test.dart
```

Supply `wire.jsonl` and nine SysEx snapshots with `SHA256SUMS`. The manifest covers the snapshots alone. The test checks ordered requests, acknowledgments and exact bank restoration. A damaged acknowledgment, wrong slot or changed reserved bit must stop the transfer without retry. The recorded acknowledgments arrived after 38.183 and 36.592 ms. Replay does not reproduce timing.

### Workstation

```sh
flutter test --no-pub tool/rehearse_workstation_store_test.dart
OPENMEISTER_WORKSTATION_REPLAY="$WORKSTATION_STORE_CAPTURE" flutter test --no-pub tool/rehearse_workstation_store_test.dart
```

Use the diagnostic directory containing a manifest for `wire.jsonl`, `original.syx`, `target.syx`, `before.syx`, `middle.syx`, `after.syx`, `panel.syx` and `config.syx`. The [rehearsal](../tool/rehearse_workstation_store_test.dart) checks the trace, protected copies and journals in a temporary catalog. The recorded plan reviewed all 128 destinations and restored only slot 128. The [full-bank restore](verification.md#full-bank-restore) was a separate experiment outside this replay. See the [physical limits](verification.md#wired-command-series).
