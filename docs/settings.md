# GM40 configuration editing

The [codec](../lib/protocol/settings.dart) parses two layouts. One wired Deluxe 40 reporting firmware 1.16 returned 16-byte reports. Controlled changes established channel and Omni readback and isolated four mute bits. The compact layout remains a reference implementation hypothesis. No official app trace establishes either layout.

### Offline settings

**APP Omni mode** controls which incoming channels the editor listens to. **Keep EQ across presets** carries the full 0–255 Presence and Resonance values between presets in APP mode and Simulator. **Keep Power Soak across presets** preserves the selected power value in the editor. These choices do not send MIDI or change the amp’s global settings.

### Wired MIDI beta

Open **Global Settings → Edit amplifier settings → Review amp defaults**. The [official app](research.md#editor-behavior-from-this-build) selects channel 1 with Omni on, Global EQ off and Global Power Soak off. Selecting a default applies that group immediately, including **Global Power Soak off** when available. Matching groups are disabled. The editor checks each change by reading settings back. This preserves stored presets. **Reset APP defaults** only resets local options.

The APP channel and Omni controls configure local MIDI handling. **Edit amplifier settings** is separate. The [physical setup permit](../lib/midi/guarded_write.dart) allows either a routing edit or one global mode change. The route must meet the [session requirements](session.md#modes-and-safety). A current four-byte configuration must agree with the mute indication. Routing edits change byte 0. A mode edit changes only bit 2 or bit 5 of byte 2. Both preserve byte 1 and send zero in byte 3. For routing, choose **Apply changes**. Global EQ applies immediately. Global Power Soak requires a positive speaker flag. Check the cabinet before switching modes. The change applies immediately. The flag only indicates a plug at the amplifier. A [CC30 output level change](device-controls.md#recall-and-power-soak) has separate status and panel checks. Codec support for an offline edit does not grant transport permission.

Matching background replies leave an open review valid. If the settings bytes, connection or verified identity change, the editor rejects the stale review. Read the settings again before retrying.

After a successful **Edit amplifier settings** readback, the editor adopts both reviewed values for **APP MIDI channel** and **APP Omni mode**, even if you edited only one AMP field. This can change which incoming controls the editor accepts. If the local routing changes, the editor clears old pedal readings and any pending fine delay adjustment. The [dialog tests](../test/device_dialogs_test.dart) use simulated MIDI.

The [offline setup analyzer](../tool/analyze_setup.dart) checks two supervised experiments. With receiver channel 1, Omni was turned off and back on. With Omni on, the channel was changed from 1 to 2 and back to 1. Both immediate and subsequent configuration reads matched, including the unchanged mode byte. The panel and bank matched their initial values at completion. Other channel combinations, filtering of incoming MIDI and power-cycle persistence remain unverified.

## Which layout is supported?

[Manual 1.3 §§8.1–8.2](https://hughes-and-kettner.com/?jet_download=6597e80fcd465910fef674245bfd514291840795#page=12)
documents receiving channel, Omni and the global power EQ and Power Soak
modes. It does not give their SysEx encodings. The [protocol overview](protocol.md)
explains the envelope, direction, XOR and competing interpretations.

The following report appears inside
[HughAndKettle’s ControlReportTest](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/amp/src/test/kotlin/io/github/markovcd/hughandkettle/amp/ControlReportTest.kt#L34).
The source omits the outer F0 and F7 delimiters. [MIT notice](capture-notice.txt).

```text
F0 00 20 44 00 10 00 0A 00 50 10 00 20 01 6F F7
```

The source checks that the message is **not** a single-control report.
Its [introducing commit](https://github.com/markovcd/HughAndKettle/commit/d164591352384227dd7d7261db8c79cc5e8b70cb)
discusses hardware reports without confirming this specific fixture’s origin,
firmware or setup. The four-byte payload and checksum independently agree with
the packet shape in [fredzo’s editor](https://github.com/fredzo/Hughes-KettnerRemote/tree/e3cc8535f6580f92db546e56bc423d550449660d).
Under that interpretation the sample means channel 1, Omni enabled, global
Power Soak enabled, per-preset power EQ, speaker plug indicated at the amp. The power modes and speaker flag in this sample remain interpretations.

[altern67’s receiver](https://github.com/altern67/GM40Remote/blob/e6bac8c487598be319e3f8f6e140e5caa0788aa3/gm40midicontroller.cpp#L700)
accepts at least 14 bytes and takes the first two payload bytes even on a
longer frame. Applied to the sample above it would report global EQ enabled.
Its [test fixture](https://github.com/altern67/GM40Remote/blob/e6bac8c487598be319e3f8f6e140e5caa0788aa3/tests/test_gm40.cpp#L71)
is a synthetic 14-byte response. These two receivers cannot independently
confirm each other. Keep the short layout offline. Never guess a layout by
truncating or padding a report.

## Exact field limits

The command is 0x50 in both directions. All payload bytes are seven-bit.
Offsets count from the first payload byte, wire byte 10 starting at zero.
All numbers in the mask column are hexadecimal.

| Length | Offset | Mask | Interpretation and editing policy |
|---|---:|---|---|
| 16 | 0 | 0F | Channel 1–16 represented as 0–15 |
| 16 | 0 | 10 | Omni enabled when set |
| 16 | 1 | 0F | Global mute 01, modulation bypass 02, delay bypass 04, reverb bypass 08. Preserve all four |
| 16 | 2 | 01 | MIDI Learn. Preserve |
| 16 | 2 | 02, 08, 10 | MIDI menu, global menu, test mode. Block settings edits |
| 16 | 2 | 04 | Candidate global power EQ enabled when set. Direct switch |
| 16 | 2 | 20 | Candidate global Power Soak enabled when set. Check the cabinet before switching modes |
| 16 | 3 | 07 | Candidate speaker jack, modified and FX Access flags. Report only. Write zero |
| 16 | 3 | 08 | Power failure. Block settings edits |
| 14 | 0 | 01, 02 | Global Power Soak and power EQ respectively. Zero means global. No channel or Omni |
| 14 | 1 | 0F | Global, delay, reverb and modulation mute bits. Preserve all four |

GM40Remote 1.1.1 names these flags in both its four-byte reader (`0x10000be84`) and writer (`0x10000b910`). The connection bar displays the highest priority reported condition and blocks writes until a full report clears it. The menu, test and power failure bits were clear in all 136 saved configuration replies checked. Their names come from the app. Physical behavior is unverified. OpenMeister excludes those bits from its editable masks. Speaker connected describes the jack indication and cannot verify a load.

With the four-byte layout, CC9 at 127 set bit 0. CC52, CC53 and CC54 at 0 set bits 1, 2 and 3 respectively. Reversing each switch restored the prior byte. No other configuration, panel or bank field changed in these isolated checks. The [mask regression](../test/gm40_mute_masks_test.dart) tests all 16 synthetic combinations against both layouts. Only the individual long-format assignments were measured. In an earlier Reverb sweep, status byte 3 changed by XOR 02, consistent with a modified flag. A [later delay test](verification.md#factory-bank-and-native-controls) restored every panel byte while this bit stayed set. Store cleared it. Compare tone values directly to check for differences.

The [Dart tests](../test/settings_test.dart) check both candidate vectors,
channel limits, flag combinations, dropped status, changed mute or Learn bits,
wrong direction, bad XOR and cross-layout rejection. All expected outbound
vectors are synthetic. Run `flutter test test/settings_test.dart test/sysex_test.dart`.

1. Start with a validated 0x50 report from the current route. Keep unknown
   payloads intact. `GmSettings.canEdit` rejects outbound frames and any set
   bit outside the listed masks. A recognized layout is only a structural
   condition. It does not establish firmware support or authorization.
2. `edit` changes only explicitly supplied fields. It returns one complete
   command. `isWrite` checks framing, direction, allowed bits and zero status.
   `apply` additionally requires a matching baseline layout and unchanged
   mutes and MIDI Learn. It predicts the resulting report, retaining status
   from the baseline. Skip a no-op before preparing an operation.
3. Require a fresh report to compare with the prediction. `matches` requires
   the same layout and all non-status bits, including preserved fields, and
   rejects an outbound echo. A matching report alone cannot prove firmware
   persistence, chronology or the physical effect. After a timeout, reread
   and inspect the state instead of automatically retrying.

The codec has no bulk reset command. OpenMeister never pairs a setup change
with a power-level command. In particular, fredzo’s settings handler may send
parameter 30 after its configuration command. That additional action can
change output power and is deliberately excluded. Enabling a global mode
can itself affect playback.

## Evidence retention

The [protocol inventory](protocol.md) identifies exact revisions and licenses.
No third-party implementation was incorporated. On December 26, 2026 the
public GitHub issue listings for those editors and the history of the fixture
were archived separately under `.research/settings/`, with source URLs and
SHA-256 digests. The review found no independent configuration write capture
in those listings. This is a limited search, not a claim that none exists.
