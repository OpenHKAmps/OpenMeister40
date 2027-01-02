# Research record

The target is **GrandMeister Deluxe 40 Remote** (Apple ID 1151127192). Keep model-specific behavior separate from GrandMeister 36 Remote and Black Spirit Remote. The evidence codes below identify the references in [the parity matrix](parity.md).

See [display and bridge measurements](#display-and-bridge-measurements) for the 90 factory screenshots, delay calibration, WMI Connect and evidence limits.

## Official references

| ID | Source | What it establishes |
|---|---|---|
| A | [US App Store](https://apps.apple.com/us/app/grandmeister-deluxe-40-remote/id1151127192) and [Apple lookup](https://itunes.apple.com/lookup?id=1151127192&country=us) | Thomann GmbH, bundle `com.de.synergetik.GM40Remote`, V1.1.1 released March 4, 2025. Metadata lists 13,518,848 bytes. Apple lists iPadOS 12 minimum. |
| S1–S5 | Apple lookup, `ipadScreenshotUrls` in listing order | S1 main editor, S2 preset list, S3 Info callouts, S4 Show Values, S5 Global Settings. **S5 reads 1.0.0 build 16090501.** These stills cannot establish V1.1.1 behavior. |
| V | [2017 manufacturer demonstration](https://www.youtube.com/watch?v=ireQX5ht8kk) | Library duplication around 1:03, memory menu 1:42, empty memory 2:09, Manage 2:52, two-pane drag and drop 3:00–4:12, destination menu 5:04, system share sheet 5:38. Times are approximate, based on silent frames. |
| M | [Amplifier manual 1.3](https://hughes-and-kettner.com/?jet_download=6597e80fcd465910fef674245bfd514291840795) | English §§2–6 cover hardware and Remote, §§8.1–8.4 cover configuration, MIDI chart and reset. The app requirements in §2.5 predate A. |
| B | [H&K MIDI guide](https://hughes-and-kettner.com/news/blog-of-tone-128-ways-midi-will-change-your-life-as-a-live-guitarist/) | Foot controller examples and CC ranges. |
| P | [Cloud of Tone](https://hughes-and-kettner.com/presets/) | iOS download, share-to-app import, library selection, non-storing audition and backup recommendation. WMI-1 and CME WIDI Jack are recommended. |
| W | [WMI-1 product page](https://hughes-and-kettner.com/?product=wmi-1) | Direct Wi-Fi and WPS network options, CoreMIDI compatibility and phantom power. |

The release notes in A place drag and drop in 1.0.1 (May 2017), full names when sharing memories in 1.0.2 (June 2017), iOS 18 rendering, device communication and sharing fixes in 1.1.0 (February 2025), and an import/export fix in V1.1.1. Include regression checks for each. A describes compatible two-way iPad MIDI interfaces and specifically excludes USB/Camera Kit for that app. P uses broader wording. USB, desktop MIDI, independent WMI support and the other target platforms require their own tests.

## Evidence handling

The December 26, 2026 study used public listings, historical screenshots, manuals and video. That study had no official app bundle or live app traffic. The separate installed-app inspection below adds static evidence. The [backlog](backlog.md) covers outstanding comparisons. Keep original files, source URLs, versions and SHA-256 manifests private. Preserve each dated source separately when content changes.

## Installed app inspection

The inspected Mac installation of the iPad app was **GM40Remote 1.1.1 (25022702)**, App Store ID `1151127192`, bundle `com.de.synergetik.GM40Remote`. Use an authorized local installation if available. Neither the app nor private records are needed to build or test this project.

1. In REA, call `open_binary` with the inner bundle path `/Applications/GM40Remote.app/Wrapper/GM40Remote.app`. Check `inspect_macho` and run `inspect_plist` on its `Info.plist`. Match the identifier, version, build and executable hash before applying earlier findings.
2. Use `decode_interface_builder` for screen connections and `get_objc_classes` to locate handlers. Use `batch_decompile` only on readable functions. Cross-check method names and selector stubs against `otool -ov "/Applications/GM40Remote.app/Wrapper/GM40Remote.app/GM40Remote"`. Leave inaccessible code unknown. Never bypass protections.
3. Finish with `close_binary`. The private records are `.research/gm40-official/25022702-rea.json` and `25022702-SHA256SUMS` in that same folder. The research root may be in the workspace parent. Keep new builds separate. Publish only independent descriptions and synthetic tests, never binaries, decompiler output or proprietary assets.

**Static findings for this build.** The settings controller leaves Global Power Soak visible without a firmware threshold. Trace `GlobalSettingsMenuTVC.hideGlobalPowerSoakCell` for the visibility decision, `GM40Access.sendInitialRequests` for startup requests and `GM40Memory.encodeWithCoder:` for the lowercase `readonly` archive key. These findings describe app code. They cannot establish actual MIDI traffic, amplifier support or successful file exchange.

To check this build locally, run `shasum -a 256 -c 25022702-SHA256SUMS` from the private manifest directory. If a file changed, identify the new build before reusing the notes. Record each finding with its method, evidence type, regression test and remaining device check.

The import handler `GM40LibraryContainer.importURL:` at `0x10002253c` accepts both GM40Memory and GM36Memory. In this build, `otool -ov` shows GM36Memory and GM36Preset inheriting GM40Memory and GM40Preset with no instance methods of their own. The import handler appends a date on name collisions. OpenMeister [reviews the model change](libraries.md#grandmeister-36-import) and uses numbered copies. These are static findings. In the [Mac test](verification.md#official-app-re-import-on-mac), GM40Remote opened a converted `.gm40memory` copy, saved edits and exported it via Share. Directly opening a `.gm36memory` file in GM40Remote and exchanging files on a physical iPad remain untested.

### Program Change and the footswitch

Static inspection shows that `GM40Access.sendPresetChange:` at `0x10002e714` passes the same slot to Program Change and the FSM single-parameter builder. The latter selects family member `00 05`, distinct from the GM40 editor’s `00 09` and amp’s `00 0A`. The companion message uses SysEx command `04`, field `5A` (decimal 90), with a zero high byte and a zero-based slot. MIDI CC90 is a separate message.

[The independent Ctrlr editor](https://github.com/fredzo/Hughes-KettnerRemote/blob/e3cc8535f6580f92db546e56bc423d550449660d/Hughes%26KettnerRemote/lua/generateMidi.lua#L327-L345) sends this pair in that order and attributes the second message to the FSM. [Synthetic session tests](../test/session_test.dart) reproduce the earlier invalid-envelope error and check that a correctly framed echo for any of 128 slots is ignored, including during a pending Program Change. Malformed frames still fail validation.

On a [wired Deluxe 40](verification.md#factory-bank-and-native-controls), sending the companion for 24B alone left the amp on 1A. OpenMeister follows Program Change and never sends this companion. Whether an FSM-432 changes its display or echoes the message remains unverified.

### Editor behavior from this build

| Method in `RemoteViewController` | Finding and implementation |
| --- | --- |
| `presetBankIUpDownButtonAction:` (0x10001b3b4), `footSwitchAction:` | BANK stages the same letter in another bank. PRESET steps from the displayed position and activates it unless MIDI Learn is armed. A–D activates a letter in the staged bank. Navigation wraps at 32 banks and 128 presets. |
| `updateFootSwitchDisplays` | A pending letter blinks. `footSwitchAction:` combines the temporary bank with the chosen letter. The upper displays read the visible preset. |
| `updateCompareIndication` | Compare disables dial, selector, effect, tap and speaker controls while preserving their indications. OpenMeister does not reproduce the separate transfer and restore calls in `buttonAction:`. |
| `tapTempoButtonAction:` | Average up to four intervals. A pause of at least two seconds resets the series. A deviation greater than 25% from the mean starts a new series using the latest interval. Clamp to 51–1360 ms. [Tests](../test/tap_tempo_test.dart) cover the boundaries. OpenMeister retains the fraction until choosing a [native time code](#delay-time-and-tempo). |
| `chickenAction:` (0x10001c590), `buttonAction:` (0x10001b930) | The Power Soak selector and Speaker Off button call the global or preset setter directly. The transfer alert belongs to a separate branch. |
| `checkPresetDifference` | Exclude global Resonance, Presence and Power Soak from the preset change marker when their modes apply. OpenMeister still compares stored banks byte for byte. |
| `knobAction:` | Moving Modulation Intensity, Delay Level or Reverb sets the matching switch on in the app. Rate, type, time and feedback do not do this. OpenMeister follows that behavior above zero and keeps its existing minimum-level bypass convention. The official setter alone cannot establish the audible result or the switch state returned by the amp at zero. |

Static inspection traced `footSwitchAction:` (`0x10001b204`) through `setActivePresetNumber:` (`0x100016224`) to `GM40Access.changePreset:` (`0x10002cf60`). The ordinary AMP path calls `sendPresetChange:` directly. No Preview or Recall prompt appeared in the inspected code. The APP path calls `transferEditPreset`. OpenMeister keeps APP browsing local and offers explicit Audition. Its [preset list](editor.md#when-the-editor-asks-for-confirmation) retains Preview. Hardware Store still uses an explicit destination and a verified backup. These are intentional differences.

In GM40Remote 1.1.1 (25022702), the AMP branch with MIDI Learn on calls `saveBackupPreset:` (`0x10002cce4`) then `sendPresetChange:` (`0x10002e714`). No destination Power Soak comparison was visible on this path. The picker handles overwrite separately. This static trace does not establish what happens to current output on a physical Store.

The official app has a full-bank transfer. The confirmation asks whether to overwrite all presets in the amp. The installed build contains `startActiveMemoryTransfer` (`0x10002e0c8`) and `sendActiveTransferMemoryPreset` (`0x10002e6b4`). These are static observations. They do not establish the wire sequence or how the amp handles a change in stored Power Soak. The [Hughes & Kettner preset guide](https://hughes-and-kettner.com/presets/) also describes transferring a whole library and recommends a backup first.

`GM40Access.storeEditPreset` at `0x10002d644` sets the level of each bypassed effect to zero before choosing the destination memory. This applies to Modulation Intensity, Delay Level and Reverb. The editor applies this rule to an explicit Store of an edited tone. Raw bank restores and copies of the stored side of Compare keep their original records.

`GlobalSettingsMenuTVC.powerSoakGlobalSwitchAction:` at `0x10000d934` sets the mode and requests settings directly. Static inspection found no confirmation in these three power controls. This does not verify runtime behavior.

`GlobalSettingsMenuTVC.defaultButtonAction:` at `0x10000d9c0` selects Omni on, MIDI index 0 (displayed as channel 1), global power amp EQ off and Global Power Soak off. The handler then requests settings (`10`). A separate `parameterUpdate:` path can send configuration. Static inspection cannot establish the order of messages on a connected rig. Verify with `otool -tvV` and the selector references in `__TEXT __objc_stubs` on the same build.

**Dial reset.** `RemoteViewController.allKnobs` at `0x100015a98` lists 13 dials. `setupUserInterface` at `0x100016664` enables reset to zero on these controls. `SynRotaryKnob.endTrackingWithTouch:withEvent:` at `0x100008764` enables the reset check in `handleTouch:` at `0x100008590` for a tap count of two or more. `setValue:animated:` at `0x100008378` clamps to the minimum, 51 ms on Delay Time. The keyboard Home equivalent is an OpenMeister addition.

**Preset labels.** `RemoteViewController.textFieldDidEndEditing:` at `0x10001db60` sets the author or name. `GM40Access.applyPresetNameAndAuthor` at `0x10002cabc` copies those fields from the edit preset to the active preset. The inspected method does not copy tone controls. OpenMeister keeps these edits in writable APP memories.

**New slots.** `GM40Memory.emptyPresets` at `0x1000060e0` creates 128 entries via `GM40Preset.initWithNumber:` and `setup` at `0x10002461c`. The [field fixture](../test/archive_integrity_test.dart) records the defaults. `friendlyName` supplies “Empty preset” or “No name” for untitled slots. OpenMeister tests exact native equality for the empty label. The reference `isEmptyPreset` at `0x100027bdc` uses preset equality. The comparison code at `0x100027c38` and `0x100027ce0` tests controls and allows conditional exclusions. It does not compare names or credits. OpenMeister requires exact archived values and no name or credit to skip replacement review.

**Level precision.** The 11 `GM40Preset.midiCtrl…` level getters from `0x1000265ec` to `0x100026e1c` narrow to float, multiply by a double 2.55, add 0.5 and truncate. This yields 127 for 50% and 229 for 90%. The separate `GM40Access.parameterUpdate:` path calls `sendSingleParameterDumpWithValue:forMidiKey:`. See [wired results](verification.md#wired-native-levels) for the exact tested scope. Timestamped private evidence includes the build hash and method addresses.

**Modulation.** `GM40Preset.midiCtrlModFx` at `0x100026ed4` and `midiPresetModFx` at `0x100027400` pack the type and percentage into one byte. `setMidiCtrlModFx:` at `0x100026f10` converts the lower six bits back to a percentage. The [CC12 and CC26 rules](protocol.md#modulation-type-and-rate) come from separate wired tests.

### Library actions

These are static observations from GM40Remote 1.1.1 (25022702). They describe which actions exist in this build. The [Mac Share test](verification.md#official-edit-and-share-export) separately verified one exported bank. Share destinations on a physical iPad remain untested.

| Controller | Evidence | OpenMeister behavior |
| --- | --- | --- |
| `ManagePresetViewController` | Rename at `0x100033b40` loads name and author. Duplicate at `0x100033524` references the suffix ` - Copy`. | [Name and credit editing](../test/managing_metadata_test.dart) preserves missing titles. Duplicate applies the suffix to named records. |
| `ManagePresetViewController` | Destination replacement at `0x1000312e4` branches on `isEmptyPreset`. Insert at `0x100032e84` checks the final record and rejects insertion on the last row. | [Replacement review](../test/library_view_test.dart) protects any credited, named or modified slot, including changes below one MIDI step. The local exact default comparison can differ from the reference test. |
| `LibraryContainerTVC` | `selectedMemoryNames` at `0x10003a26c`, Share at `0x10003cd78` and Delete at `0x10003d01c` support several memories. `deleteMemoriesByName:` at `0x10003cbdc` skips the active one. | [Select](preset-manager.md#export-or-delete-a-selection) protects the active and read-only memories from batch deletion. Recovery copies, review by record revision and desktop ZIP export are OpenMeister choices. |

## Local research root

Historical observations and revision identifiers refer to the original project before the split. This checkout contains the public source references, synthetic tests and required license notices. Private captures, manufacturer archives, original screenshots, local device data and backups are excluded.

For offline replay set `OPENMEISTER_RESEARCH` to the absolute path of an existing private evidence root. The default is the ignored `.research` directory at the repository root. Examples of paths beginning with `.research/` in these guides are relative to that convention. An external directory can be reused in place without copying evidence into source control. This variable points to the parent of `libraries/`, `command-verification/` and `probe/`. Named capture arguments still identify individual directories. Keep originals and SHA-256 manifests intact. Save new analysis separately.

```sh
export OPENMEISTER_RESEARCH="/absolute/path/to/private/evidence"
export COMMAND_CAPTURE_ROOT="$OPENMEISTER_RESEARCH/command-verification"
```

Use the explicit local capture arguments in [command replay](command-replay.md), [probe analysis](probe-analysis.md), [editor replay](probe-analysis.md#editor-replay) and [Store replay](command-replay.md#store-and-restore-replay). Select the correct original and intermediate probes for the recorded experiment. Missing evidence means a replay is unavailable. Never substitute another capture or send a recorded message to hardware.

With a private evidence set and initialized source checkout, `python3 -B tool/check_research.py` checks the local manifests and tracked-file exclusions. Run `python3 -B tool/test_check_research.py` for synthetic corruption and path checks. The checker resolves historical paths beginning with `.research/` inside the selected root, even if its name differs. Three recorded cross-study references require the owning manifests to agree. A digest covers only listed files. It cannot authenticate an origin or identify a missing dataset.

## Display and bridge measurements

### Factory screenshots and display precision (E01–E07, E11)

The local **Factory_Presets_GM40.pdf** has the same SHA-256 as [the distributor copy](https://algam-akeneo-prod.s3.eu-west-3.amazonaws.com/public/products/7/a/7/5/7a75bdcd652598b6514ecb71ce6d0a9e95f081f8_Factory_Presets_GM40.pdf), `238e4e4d700e8687c2bdcfe42733c22aaac530358e3b14c8448a701a0d42bfa7`. PDF metadata dates it January 11, 2017. Its 46 pages contain 92 panel images. The last page repeats the first. The 90 distinct panels show slots **1–90** in APP mode. There is no evidence here for the other 38 slots. The local amplifier manual also matches [manual 1.3](https://hughes-and-kettner.com/?jet_download=6597e80fcd465910fef674245bfd514291840795) byte for byte.

The comparison used [fredzo's factory40.gm40](https://github.com/fredzo/Hughes-KettnerRemote/blob/e3cc8535f6580f92db546e56bc423d550449660d/Hughes%26KettnerRemote/resources/factory40.gm40) as a **candidate** for the numeric settings behind each image. It is a third-party file with unknown provenance. The images and this file may share a source. Neither the bank nor the images are licensed here for redistribution.

### Installed factory tables

GM40Remote 1.1.1 (25022702) includes `factory_preset_name_table.dat` and
`factory_preset_midiamp_table.dat`. Each has 90 entries. The [offline
verifier](../tool/verify_factory_reference.dart) checks all three input
hashes, imports the local community bank with the production text reader,
then compares each name and the packed representation of each tone. It
does not launch the app, open MIDI ports or write out the tables.

```sh
dart tool/verify_factory_reference.dart \
  /Applications/GM40Remote.app/Wrapper/GM40Remote.app \
  "$FACTORY_BANK"
```

Set `FACTORY_BANK` to the path of the [pinned community file](libraries.md).
All 90 names and all 1,440 data bytes matched. The 13 native levels follow
the [preset order](protocol.md), including Resonance before Presence.
Bytes 13 and 14 are always zero. The last byte agrees with the stored
flags plus Noise Gate in bit 7. FX Loop and Power Soak never vary in
these rows, so this comparison cannot isolate those fields. The data is
a local reference format, separate from 32-byte MIDI records.

The installed `GM40Memory.setValuesForMidiKeysWithDictionaries:` at `0x100006680` calls `factoryPresetMemory` and `similarPreset:` before copying name and author. At `0x10000652c` the similarity check uses a threshold of 0.01, excludes channel Volume and includes power and post-EQ. [OpenMeister's labels](../lib/library/amp_labels.dart) require an exact match of the known fields, with a labeled Volume exception for the pinned first 90 rows. Conflicting reference labels fall back to the bank and letter. No match assigns a slot or changes metadata.

This covers neither author metadata nor slots 91–128. It does not establish
which tables the app uses at runtime or what any amp currently stores.
Keep all three inputs private.

### Delay time and tempo

Reading the panel numbers before matching the images matters. JPEG extraction orders the first page as 1, 2, then each subsequent pair as even, odd. I transcribed the BPM and slot displays from separate contact sheets, checked unclear text against the larger image, and compared by slot.

All 90 BPM displays, spanning 38 different raw codes, agree with the following calculation. For the raw eight-bit delay code D, compute milliseconds as `51 + D × 1309 / 255`. Compute BPM as `round(60000 / milliseconds)` **before** rounding milliseconds for display. Rounding milliseconds first disagrees on slots 10, 18, 28, 64, 72, 74, 82, 84 and 85.

| Slot | Raw code | BPM in image | BPM after early millisecond rounding |
|---|---:|---:|---:|
| 10 | 13 | 510 | 508 |
| 28 | 62 | 162 | 163 |
| 72 | 34 | 266 | 265 |
| 85 | 17 | 434 | 435 |

Slot 2 displays 1176 BPM with the delay switch dark. A bypassed effect can still have a visible tempo.

Static inspection of build 25022702 confirmed the conversion independently. `RemoteViewController.setBeats:` divides 60000 by BPM. `GM40Preset.setDelayTime:` clamps the result to 51–1360 ms. `midiCtrlDelayTime` rounds the normalized interval to the nearest of 256 codes and `midiPresetDelayTime` uses the same conversion. `beats` computes the display before millisecond rounding. The private evidence index is `25022702-delay.json` with its own SHA-256 file.

[OpenMeister's physical test](verification.md#wired-delay-time) compared standalone CC4 with native parameter 4. It did not record the official app's outgoing traffic or measure the audio delay.

### Percentage and indicators

[Apple screenshot S4](research.md) shows slot 1 with percentages enabled. For the corresponding settings the rounded percentage of the full eight-bit knob value matches the visible ordinary level and EQ numbers. Reducing to seven bits first loses precision. For example, 45/255 gives delay level 18%, while 22/127 gives 17%. Both gain and presence at 154/255 show 60%, while 77/127 gives 61%. The modulation rate in that example is zero, so it cannot determine the nonzero rate conversion.

I sampled a 5×5 pixel center region on each switch and classified green-channel means of at least 100 as lit. Observed dark means were 55–57, lit means 182–229. For grouped red lamps I selected the highest mean red intensity. All 90 panels matched the following comparisons.

| Visible item | Result against the text bank |
|---|---|
| Reverb, Delay, Modulation | Lit at nonzero level or intensity, respectively 78, 56 and 35 slots |
| Gate and Boost | Matched the switch fields, 18 and 39 lit |
| FX Loop | All 90 off. This cannot validate the enabled state. |
| Channel | Clean 33, Crunch 21, Lead 14, Ultra 22 |
| Modulation selector | Top two bits of the packed byte. Chorus 45, Flanger 20, Phaser 14, Tremolo 11 |
| Letter | A–D by zero-based slot modulo four |

The LED comparison covers stored sounds. Live bypass and an edit buffer can differ from the states obtained by recalling a preset.

### Dial geometry

For each sampled control I located the dark pointer within the knob's outer ring and fitted a circle to distinct pointer centroids. With zero degrees straight up and clockwise positive, gain, delay level, modulation intensity and reverb matched a linear −135° to +135° sweep within 1.7°. Modulation rate fits the same sweep using the low six bits divided by 63. The four channel and modulation selector stripes had principal axes near −43°, −13°, +17° and +48°. Only APP and 40 W were sampled for the other selectors.

The **Time** pointer in slot 1 shows about −7° at raw 78. A linear sweep predicts about −52°. The original screenshot fit used 38 codes up to 187 and extrapolated above them.

In build 25022702, `RemoteViewController.setupUserInterface` configures the time knob and `SynRotaryKnob.angleForValue:` interpolates the normalized interval to pointer travel. The [faceplate](../lib/ui/amp_faceplate.dart) uses the following points, including the final segment above the screenshot range. The [dial tests](../test/editor_test.dart) check each join and midpoint.

| Fraction of the delay range | Fraction of the 270° sweep |
| --- | --- |
| 0 | 0 |
| 0.533 | 0.820 |
| 0.965 | 0.992 |
| 1 | 1 |

Only the pointer follows this curve. Time codes remain linear.

### WMI Connect and bridge conditions (H01–H04)

[WMI-1 manual 1.0](https://hughes-and-kettner.com/?jet_download=a557e92fee3f850c571b2e31635fbf419291da76), pages 5–11, distinguishes several states that a single connection light cannot express.

- Access point mode works without a router. The factory network name suffix uses the last six MAC characters. The module and network labels may be changed. A label alone is insufficient for identifying a previous backup.
- If an existing client network is unavailable, the manual describes temporary open access point recovery. AP and Client flash **together** for this mode. They flash **alternately** for WPS. A temporary open network has no password protection. Device provisioning and reset were not attempted.
- The WPS/TCP lamp flashes while waiting for router enrollment. A steady lamp indicates a TCP connection. The Data lamp indicates traffic. These are distinct from decoding a valid amplifier response.
- After enrollment the manual allows **at least 60 seconds** for WMI Connect discovery. A failed short passive scan during setup is insufficient evidence that the device is absent. The [Deluxe 40 connection panel](midi.md) now offers a cancellable 65-second **Listen after WPS** window. This listens for announcements without starting enrollment. Switching modes can require changing the host Wi-Fi network.
- MIDI In 2 accepts an external foot controller. The manual also illustrates a processor inserted between amp MIDI Out and WMI In 1. A processor that filters SysEx could leave program changes working while breaking bank reads. Test each path separately.

[WMI Connect 1.2.0](https://apps.apple.com/us/app/wmi-connect/id962663398) ties the current network label to network and location permissions. Its screenshots distinguish the selected module's address and name from the connected network, show separate AP and client settings, and include both a Done control and an Apply control. Actual commit timing, messages and persistence are unknown. There is no evidence here that OpenMeister40 needs location permission for manual host entry.

The [firmware 1.16 report](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/docs/wmi-1.md) supplies additional third-party observations. Its reported 11.1 ms median is for byte echoes, while a footswitch preset block took about 120 ms. The report mentions bridge buffering until the next client transmission and an idle disconnect near 30 seconds. These are three different timing measurements. Test delayed and batched responses, an unchanged value producing no reply, and a program change followed by effect switches before the full value block. Neither a TCP echo nor a missing control report proves an edit was applied. The report does not establish how the official app arms a store or configures the bridge.
