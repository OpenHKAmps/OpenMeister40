# GrandMeister Deluxe 40 controls

[Manual 1.3, English page 12, §8.3](https://hughes-and-kettner.com/?jet_download=6597e80fcd465910fef674245bfd514291840795#page=12) lists 25 controls. [Hughes & Kettner’s MIDI guide, part 3](https://hughes-and-kettner.com/news/blog-of-tone-128-ways-midi-will-change-your-life-as-a-live-guitarist/) adds value ranges. The guide occasionally refers to the GrandMeister 36. The chart combines those sources with editor conventions. See the [command ledger](commands.md) for the evidence per command.

On one wired Deluxe 40 reporting firmware 1.16, supervised tests covered **25 of 25 controllers** at selected values. These included the [21 Live controls](../lib/midi/live_controllers.dart), CC9 and emulated CC7/20 pedal inputs. The initial series withheld CC30 because speaker connection was unconfirmed. A [separate diagnostic](verification.md#december-30-wired-follow-up) later sampled all five sectors with a speaker connected and Master at zero. This is evidence about messages and amplifier readbacks. It does not establish every value, audible output, a physical pedal or a shipping build. See [session restrictions](session.md#modes-and-safety) before interpreting a control as available for physical use.

## Controller chart

Use [the Dart definition](../lib/amp/parameters.dart) for visible names and selectable values. All CC inputs are seven-bit. A dash in the last column means no independent field in the candidate GM40 preset record. Live settings can still change the sound.

| CC | Function | Treatment | Preset field |
|---|---|---|---|
| 1 | Modulation intensity | Zero level implies off without switch evidence | 1 |
| 4 | Delay time | 51–1360 ms, 256 native steps or 128 CC4 steps | 4 |
| 7 | Soft volume | Expression pedal limited by preset volume | — |
| 9 | Mute | Transient output mute. See the conflicting release evidence below | — |
| 12 | Modulation | Four types with rate within each quarter | 12 |
| 20 | Soft gain | Pedal, separate from direct gain | — |
| 21, 22, 23 | Bass, mid, treble | Preamp EQ | 21, 22, 23 |
| 24, 25 | Resonance, presence | May be overridden by global EQ | 24, 25 |
| 26 | Modulation speed | 64 steps in the current type | Shared with 12 |
| 27 | Delay feedback | Repeat amount | 27 |
| 28 | Delay level | Zero level implies off without switch evidence | 28 |
| 29 | Reverb level | Zero level implies off without switch evidence | 29 |
| 30 | Power Soak | Five sectors, subject to global override. Direct selection and readback | 30 |
| 31 | Preamp channel | Four sectors | 31 |
| 52, 53, 54 | Modulation, delay, reverb switches | Bypass separate from amount | — |
| 55 | Serial effects loop | Switch | 55 |
| 56, 57 | Hard gain, channel volume | Direct controls | 56, 57 |
| 63, 64 | Noise gate, boost | Switches | 63, 64 |

The rear gate setting, cabinet controls and Master have no entry in §8.3. Do not expose them as remotely writable. MIDI channel, Omni, global EQ and global Power Soak are setup options (§§8.1–8.2), separate from CC30 and CC31. Do not assume a received setup bit has been verified by the manual.

## Ranges and conflicts

- CC31 selects Clean, Crunch, Lead or Ultra at 0, 32, 64 and 96 respectively. CC12 uses those same boundaries for Chorus, Flanger, Phaser and Tremolo. CC12 also sets five rate bits. The editor carries the current speed into a type change. CC26 selects one of [64 rates](protocol.md#modulation-type-and-rate) without changing type.
- CC30 selects speaker off, 1 W, 5 W, 20 W and 40 W starting at 0, 26, 52, 78 and 102. These are the guide’s published boundaries. Splitting the range into five equal parts would give different transitions. The SysEx preset holds an ordinal. The internal 31-step spacing represents those five ordinals. A live report such as 95 maps to the 20 W sector, whose internal representative is 93. The separate firmware 1.16 diagnostic mapped CC30 inputs 65, 39, 0, 90, 115 and 90 to ordinals 2, 1, 0, 3, 4 and 3. These samples leave the exact transitions unverified. Never send a power change for discovery.
- The guide’s prose reverses CC52 relative to its table and its CC53/64 rows overlap at 64. The editor uses 0–63 off and 64–127 on. Wired tests confirmed CC52–54 endpoints and the opposite mute polarity of their [configuration bits](settings.md#exact-field-limits), plus CC9 values 0 and 127. These observations do not resolve every boundary. Use 57 for channel volume, supported by §8.3 and the guide’s chart despite 75 in the guide’s closing prose.
- The manual’s §4 tempo example uses different endpoints from §8.3 and omits the offset in its ratio. The guide gives another minimum. We use §8.3 and interpolate linearly, rounding to the nearest millisecond. A 500 ms tap selects CC4 value 44. The seven-bit estimate is 505 ms. The [editor](../lib/ui/amp_editor.dart) uses the eight-bit code when available. Native code 88 displays as 503 ms. Do not present this as measured timing or exact iPad rounding. Values 10, 63 and 121 correspond to estimates of 154, 700 and 1298 ms.

## MIDI and SysEx domains

[Message parsing](../lib/amp/midi.dart) takes exactly one complete event. CC uses status B0–BF followed by controller and value. Program Change uses C0–CF followed by a zero-based slot. The status low nibble maps to channels 1–16. Program 0 maps to 1A and 127 maps to 32D. A program selection during armed Store can overwrite a preset (§2). Never probe with a Program Change. In the December 30 diagnostic, two panel reads after each of five external recalls showed the requested program in edit-buffer byte 12. The app uses the startup address as a display hint. [Confirmed recall](commands.md#output-checks) also requires an explicit target, two matching tone replies and a final status check.

[HughAndKettle’s third-party firmware 1.16 notes](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/docs/wmi-1.md) report a 256-position delay via CC4 followed by CC36 at 0 or 64. The low bit is the latter’s top data bit. An earlier Workstation delay check used CC4 alone. Values 44 and 0 yielded native 88 and 0 through edit, Revert, Redo and Revert. The [Workstation display times](verification.md#december-30-wired-follow-up) were calculated from those codes. The third-party notes also report controller 80 for Store state and 16 for slot indication. These observations are outside §8.3. Six [CC4/36 pairs](verification.md#factory-bank-and-native-controls) passed on firmware 1.16. Native SysEx fields 80 and 16 were verified separately. Standard CC80 and CC16 remain unverified.

Wired pedal emulation at 126 and 127 produced native volume reports on 57 for CC7 and gain reports on 56 for CC20. The [performance analyzer](../tool/analyze_performance.dart) checks corresponding panel values. At 127 neither input restored its starting native value in these trials. Separate native restores were needed. A hard-control report cannot identify a pedal position. The editor treats a confirmed pedal command as driver delivery only.

§8.3 describes release of mute on volume or channel change or restart. In the wired test the mute bit stayed set after CC57 and CC31, including a fresh connection after the channel change. A separate native volume restore was followed by explicit mute-off feedback. These observations do not settle physical knob behavior, power cycling or audible mute. [Session behavior](session.md#mute-evidence) separates stale indications from current reports.

APP, Simulator and verified wired Live support 256 steps for Modulation Intensity, Bass, Mid, Treble, Resonance, Presence, Delay Feedback, Delay Level, Reverb, Gain and channel Volume. These [11 levels](protocol.md#native-levels) and [Delay Time](protocol.md#native-delay-time) use native SysEx on the wired route. Revert, Redo and Audition retain the low bit.

[Conversion](../lib/amp/conversion.dart) projects continuous SysEx values to their upper seven bits for CC compatibility. Edited CC values expand to the nearest point on a full 0–255 scale. This is an editor convention. In a separate wired diagnostic, Reverb changed from native 42 to 41 and back to 42 using SysEx. A CC alone can miss a low bit set by a pedal. The modulation byte splits into two high type bits and six rate bits. Retain the original raw fields when editing so unrelated values survive unchanged. Preserve the underlying record separately for reserved bytes. Channel and soak representatives follow the convention observed in [fredzo’s editor](https://github.com/fredzo/Hughes-KettnerRemote/tree/e3cc8535f6580f92db546e56bc423d550449660d). No third-party code or graphics were incorporated.

## Verification

Run `flutter test test/amp_test.dart` for chart completeness, all selector inputs, delay round trips, all 16 channels and 128 program addresses, malformed events and eight-bit projection preservation. The offline starting sound is synthetic. These tests establish software behavior only.

Open questions include unsampled controller values and firmware, switch boundaries, FSM-432 tap messages, pedal curves, manual mute release and setup overrides. Preserve model, firmware, source, channel, event order and exact payload privately. The [control analyzer](../tool/analyze_controls.dart) and [performance analyzer](../tool/analyze_performance.dart) work on recorded events offline.

The private snapshots in `.research/manual/` have a SOURCES manifest and SHA256SUMS. SHA-256 of manual 1.3 is `f5604f5914d562e63c7d04480c0cdc8c45d103df54e13ddaaa6e156621c87fc0`. SHA-256 of the December 26, 2026 guide snapshot is `a1d4d7c265289d26b29237643681d69d4308c2bac31b1ffd930091128fe04eae`.
