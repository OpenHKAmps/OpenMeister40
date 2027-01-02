# Deluxe 40 command ledger

**25 of 25 controllers** in [manual §8.3](parameters.md) were exercised at selected values on one wired GrandMeister Deluxe 40 reporting firmware 1.16. The original series covered 24 controllers. The [December 30 diagnostic](verification.md#december-30-wired-follow-up) covered CC30 separately with a speaker connected and Master at zero. That diagnostic also exercised Program Change outside the app. The [headless app test](verification.md#wired-recall-and-power-soak) exercised 5 W, 20 W, 1A and 24B. The confirmation UI used synthetic MIDI. The measurements concern MIDI traffic and readbacks. Audible behavior, full ranges, other firmware, official app interoperability and end-to-end operation of a distributed build remain unverified.

Use [device controls and recovery](device-controls.md) for the operating procedure. [Offline command replay](command-replay.md) describes the evidence checks. No private preset data is needed for the [documentation test](../test/commands_documentation_test.dart).

## When physical commands are available

The editor starts in monitor mode. The wired MIDI beta requires one serial MIDI device with exactly one input and one output, a solicited edit-buffer reply and a matching Deluxe 40 identity. A port name or unsolicited identity cannot qualify a route. Split ports and recognized wireless links remain read-only for physical operation. The simulator uses an independent synthetic bank.

- **Live** covers 21 controllers after explicit opt-in. A controller edit can change the current sound without storing it. Revert and Redo reuse the same Live permission and controller allowlist. An interrupted sequence can leave partial changes. Delay Time and [11 levels](protocol.md#native-levels) use native 256-step edits. Other Live controls use CCs.
- **Toggle** applies only to Global Mute. A tap requests the opposite of the displayed state. If fresh settings already show that state, no command is sent. Otherwise the app sends one CC 9 and checks the result.
- **Confirmed** uses a single-use permit. A panel recall, Power Soak selection or pedal **Send** authorizes one command without another prompt. Pedal delivery carries no position guarantee. Power Soak and Program Change also require the [output checks](#output-checks).
- **Partial** means a supervised experiment observed a response at selected values. **Untested** means the experiment was withheld. Neither status grants permission.

A known receive-channel mismatch blocks Live, Global Mute and both pedals, including at the last check before sending. A tone refresh or compact settings reply cannot clear the restriction. Match the APP channel to AMP or check the amp’s Omni setting.

Moving Modulation Intensity, Delay Level or Reverb in the editor can send its paired switch as part of the same Live edit. A repeated value leaves bypass alone. Incoming level messages never trigger a switch write. On a verified route, a native level at odds with the indicator can trigger one settings read after a 250 ms pause. This behavior has [simulated coverage](../test/session_feedback_test.dart). On [one wired GM40](verification.md#wired-effect-bypass), a level CC alone left bypass set. The editor’s paired switch cleared it for all three effects. A physical knob turn remains a separate check.

## Controller checklist

Numbers are decimal. The editor control and binding columns match [the parameter definitions](../lib/amp/parameters.dart). Field numbers below denote native parameter IDs. A returned CC alone is insufficient evidence. The original command series included bank comparisons. Later panel and configuration checks have a narrower scope.

| CC | Editor control | Binding | Wired policy | Physical evidence | Observation and limits |
| ---: | --- | --- | --- | --- | --- |
| 1 | Mod intensity | modIntensity | Live | Partial | Modulation intensity changed in field 1 and returned. Bypass is separate. |
| 4 | Delay time | delayTime | Live | Partial | CC4 produced twice the input at 12 sampled values. The editor sends native Delay Time for the extra step. [Six CC4/36 pairs](verification.md#factory-bank-and-native-controls) passed. Audible timing remains unverified. |
| 7 | Volume pedal | softVolume | Confirmed | Partial | Emulated pedal values 126 and 127 affected field 57. Separate native recovery was needed. |
| 9 | Mute | mute | Toggle | Partial | Values 127 and 0 set and cleared global mute mask 01. Fresh configuration confirmed both. |
| 12 | Modulation type | modType | Live | Partial | Type and five rate bits changed together. Field 12 retained its low bit with even and odd starting rates. Audible names remain unchecked. |
| 20 | Gain pedal | softGain | Confirmed | Partial | Emulated pedal values 126 and 127 affected field 56. A native restore returned gain to baseline. |
| 21 | Bass | bass | Live | Partial | Bass changed in field 21 and returned. |
| 22 | Mid | mid | Live | Partial | Mid changed in field 22 and returned. Audition also changed its low bit. |
| 23 | Treble | treble | Live | Partial | Treble changed in field 23 and returned. Audition also changed its low bit. |
| 24 | Resonance | resonance | Live | Partial | Field 24 changed and returned. A [direct recall after restart](verification.md#global-eq-across-recalls) reported 100 → 99. |
| 25 | Presence | presence | Live | Partial | Field 25 changed and returned. [Recall](verification.md#global-eq-across-recalls) reported 215 → 214 on one run and held 215 after restart. |
| 26 | Mod speed | modRate | Live | Partial | The upper six data bits selected rate. Checked pairs mapped to the same step. All four types retained their type bits. |
| 27 | Feedback | feedback | Live | Partial | [macOS and Chrome](verification.md#wired-live-checks-in-macos-and-chrome) sent 1 then 0. Field 27 read back 2 then 0. [Revert](verification.md#post-review-wired-check) reproduced this on 24B. |
| 28 | Delay level | delayLevel | Live | Partial | Delay level changed in field 28 and returned independently of the bypass test. |
| 29 | Reverb level | reverbLevel | Live | Partial | An editor knob change also sends CC54 when crossing into or out of bypass. This pairing passed a wired readback. Field 29 changed and returned. A separate passive sweep produced 19 native reports. |
| 30 | Power Soak | powerSoak | Confirmed | Partial | External diagnostic observed all five panel ordinals. App values are 0, 31, 62, 93 and 124. The wired app test covered 62 and 93. Attenuation, boundaries and load integrity remain unverified. |
| 31 | Channel | channel | Live | Partial | Clean to Crunch, Lead and Ultra and back. Spontaneous panel reports matched requested reads. |
| 52 | Modulation | modOn | Live | Partial | Modulation bypass mask 02 set at 0 and cleared at 127. Panel and bank stayed unchanged. |
| 53 | Delay | delayOn | Live | Partial | Delay bypass mask 04 set at 0 and cleared at 127. Panel and bank stayed unchanged. |
| 54 | Reverb | reverbOn | Live | Partial | Reverb bypass mask 08 set at 0 and cleared at 127. Panel and bank stayed unchanged. |
| 55 | FX loop | fxLoop | Live | Partial | Loop switch changed and returned. No external signal path was tested. |
| 56 | Gain | gain | Live | Partial | Direct gain changed in field 56 and returned. Soft gain uses CC20. |
| 57 | Volume | volume | Live | Partial | Channel volume changed in field 57 and returned. Master has no listed CC. |
| 63 | Noise gate | noiseGate | Live | Partial | Gate enable changed and returned. Threshold has no listed CC. |
| 64 | Boost | boost | Live | Partial | Boost changed and returned. The 63/64 boundary needs separate testing. |

Five [control profiles](../tool/analyze_controls.dart) account for 22 change-and-return cycles over 17 distinct controllers. Additional [performance profiles](../tool/analyze_performance.dart) cover channel selection, mute, the three effect switches and both emulated pedals. Repeated values and separate native restores do not increase controller coverage. The [paired CC4/36 test](verification.md#factory-bank-and-native-controls) used a computer as the sender. Physical expression pedals, FSM-432 timing, CC16 slot reports and CC80 Store reports still need verification.

The masks above are hexadecimal in byte 1 of the four-byte configuration payload. [Compact configuration](settings.md#exact-field-limits) has a different candidate mapping. The mute bit remained set after MIDI changes to channel volume and amp channel, including a fresh connection after the channel change. Explicit mute-off feedback followed a separate native volume restore. A transition alone leaves [physical mute uncertain](session.md#mute-evidence). Physical knobs and restart behavior remain open.

## Other messages and workflows

SysEx command numbers are hexadecimal. See [protocol framing](protocol.md#frame-and-direction) for direction, addresses and checksums. The [transport](../lib/midi/transport.dart) enforces a narrower output policy than the codec can represent.

| Operation | Physical policy | Evidence and remaining checks |
| --- | --- | --- |
| Universal identity 06 01 → 06 02 | Eligible route only | A solicited panel preceded model identification. Two recorded read sequences returned firmware 1.16, with one extra startup panel check on the first pass. No serial number or proof of physical disconnection. |
| Panel and stored reads 00 → 40 | Read | The edit buffer has a separate address. All 128 individual stored replies matched corresponding full-bank records. Edit-buffer byte 12 matched five external recalls on one unit. Recall checks the requested address twice. There is no automatic return to an inferred slot. |
| Bank 01 → 41 | Read | Two matching 4,108-byte bank reports are required for a protected backup. Names, configuration and unsaved edits are outside the bank. |
| [Compare in AMP](editor.md#compare-presets) | Read only | Tap uses a cached reference or requests one stored slot (`00`). Hold requests the full bank (`01`). Neither sends a Program Change. [Synthetic checks](verification.md#compare-checks). |
| Factory 11 → 51 | Explicit read on verified GM40 | [Two matching replies](verification.md#factory-bank-and-native-controls). This action creates a read-only catalogue reference. |
| Configuration 10 → 50 | Read | A 16-byte reply was measured. The 14-byte candidate stays offline. Status bits, including speaker detection, remain provisional. |
| Receive channel and Omni 50 | Apply changes | Channel 1 → 2 → 1 with Omni on, and Omni on → off → on with channel 1. Immediate and subsequent reports agreed. Receiver filtering and power-cycle persistence remain untested. |
| Global EQ and global Power Soak modes | Experimental | Headless Workstation read back each mode off and on separately on firmware 1.16. Global EQ applies directly. Global Power Soak applies directly after the speaker-jack check. Check the cabinet first. |
| Native parameter 04 | Live for Delay Time and 11 levels only | [Delay Time](verification.md#wired-delay-time) passed at seven codes. [Each level](verification.md#wired-native-levels) changed by one native step and returned. Bass also passed Live, Revert and Redo. |
| Program Change C0–CF | Confirmed | Two panel reads agreed after each of five external recalls, the 1A and 24B Workstation recalls and a [same-slot recall](verification.md#post-review-wired-check) after editing Feedback. Preview stays local. An [external announcement](session.md#external-program-changes) can trigger reads only. An armed physical Store can turn recall into a preset write. |
| Audition APP tone | Direct with Live | The earlier all-CC sequence echoed 19 controls with global EQ active. The updated sequence with native levels and Delay Time has [simulated coverage](../test/wired_audition_test.dart) only. |
| Stored slot 40 → 4F and differential restore | Confirmed | Slot 128 passed individually. The [full bank test](verification.md#full-bank-restore) then changed and restored all 128 slots. All 256 writes received a checked ACK and exact readback. These tests kept stored power levels unchanged. Changing stored levels and interrupting a transfer remain untested on hardware. |

The [startup recheck](../test/wired_session_test.dart) handles one topology interruption on the same eligible route. A missing panel can trigger a fresh read. A model mismatch or identity timeout needs manual review. Live stays off after recovery. A matching model cannot identify a particular unit.

## Output checks

[Recall and Power Soak](device-controls.md#recall-and-power-soak) require a verified wired route, a current panel and a solicited 16-byte configuration with supported bits. Store and MIDI Learn must be off. The amp must accept the selected MIDI channel through a matching receiver or Omni. [PRESET and A–D](editor.md#browse-banks-and-presets) trigger recall directly in AMP. The preset list offers **Recall N**. Preview and local Store mode keep panel steps local. Selecting a Power Soak level applies it directly. Recall and nonzero CC30 require a positive speaker-jack bit. Verify a suitable cabinet is connected first. Only CC30 value 0 (Speaker Off) skips the jack and cabinet checks.

Before sending, the app checks that a fresh configuration matches the initial settings exactly. Recall requires two solicited edit-buffer replies with the requested slot and identical preset bytes. CC30 requires one solicited panel with the requested Power Soak step. Both then require supported final status with unchanged receiver, global settings, mute and jack state. Effect bypass and modified flags can change. An echo cannot replace these reads. Once panel verification starts, even a repeat of the same program number can indicate a second recall. It stops verification.

[Transport checks](../test/wired_identity_test.dart) and [dialog checks](../test/device_dialogs_test.dart) use synthetic replies. A change in speaker-jack status invalidates the previous wattage. Recall, nonzero Power Soak and Global Power Soak need a fresh panel and settings check. Losing the plug indication during a Global Power Soak change prevents a verified readback. A command already sent may have taken effect. Read the current tone and settings again before any further action. No automatic retry or rollback occurs.

## Store and MIDI Learn in the official app

[GM40Remote 1.1.1 (25022702)](research.md#installed-app-inspection) uses decimal field IDs inside SysEx command `04` hex. These findings come from static ARM64 inspection. Standard CC16 and CC80 use separate messages.

- **Hold Store.** The AMP branch of `storeEditPreset` calls `sendStorePreset` (`0x10002e83c`) which constructs field 16 with value 127. The outgoing payload contains no slot address. In the opposite direction, the receive handler at `0x10002fc44` compares a Store report’s value with the edit preset number. A received slot number cannot be reused as an outgoing Store value.
- **Tap Store.** The Store button sets the configuration’s MIDI Learn flag. The field 80 getter `midiCtrlMidiLearn` (`0x10001368c`) encodes off as 0 and on as 127. Its setter treats values above 126 as on. The settings report separately carries Learn in byte 2, bit 0. This is part of Store destination selection. It provides no evidence of assignable knob mappings.

OpenMeister uses [incoming Store guards](../test/gm40_bank_interruption_test.dart) and conservatively treats field 80 or CC80 values of 64 and above as armed. Store uses addressed records (`40` hex) with explicit destinations and readback. Neither native field is enabled for output. The verified [128-slot restoration](verification.md#full-bank-restore) used addressed records. The [January 1 probe](verification.md#factory-bank-and-native-controls) verified native fields 16 and 80 on one GM40.

The editor retains addressed Store because it binds the write to a specific reviewed destination. Native Store commits the current edit buffer without a destination in the message. An armed amp can overwrite a slot on Program Change.

## Store and recovery boundaries

A single Store saves a bypassed effect at zero because the preset has no independent on/off field. Enable Modulation, Delay or Reverb before saving to keep its level. Arming Store leaves the draft intact. Compare copies the saved tone and a raw restore keeps every original level.

The [wired Store policy](../test/wired_store_policy_test.dart) requires paired bank evidence and one **Store** or **Restore** confirmation of the plan. A fresh bank preflight and each addressed baseline must match. The addressed `40` record carries the reviewed source Power Soak level. The confirmation shows each changed level by slot. Opaque bits must match the destination. The write sends no CC30, Program Change, panel edit or global settings command.

The application checkpoints uncertainty **before** handing off each approved write. A checked 13-byte ACK and exact addressed readback are required before advancing. A final bank comparison includes untouched records.

[Transfer history](protocol.md#interrupted-transfer-recovery) uses the protected snapshots and journal to compare current bytes with both originals and targets. Unexpected changes are conflicts. Never infer that a timeout left a slot unchanged. Recovery requires review and fresh approval. There is no automatic retry, rollback or continuation. [Store replay](command-replay.md#store-and-restore-replay) covers the measured one-slot scope. A separate [wired test](verification.md#full-bank-restore) exercised all 128 slots. Interrupted handoffs and journal recovery have synthetic coverage only.

## Check the ledger

Run the offline checks from the project root with dependencies already resolved.

```sh
flutter test --no-pub test/commands_documentation_test.dart test/gm40_command_matrix_test.dart test/gm40_command_session_test.dart
```

The documentation check validates the controller list, labels, bindings, policy and stated coverage counts. The command matrix and injected transport tests exercise software behavior. [Offline replay](command-replay.md) checks the earlier command series. The December 30 follow-up is recorded separately in [verification](verification.md#december-30-wired-follow-up).
