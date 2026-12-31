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

The December 26, 2026 study used public listings, historical screenshots, manuals and video. No official app bundle or live app traffic was available. The [backlog](backlog.md) covers outstanding comparisons. Keep original files, source URLs, versions and SHA-256 manifests private. Preserve each dated source separately when content changes.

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

### Delay time and tempo

Reading the panel numbers before matching the images matters. JPEG extraction orders the first page as 1, 2, then each subsequent pair as even, odd. I transcribed the BPM and slot displays from separate contact sheets, checked unclear text against the larger image, and compared by slot.

All 90 BPM displays, spanning 38 different raw codes, agree with the following calculation. For the raw eight-bit delay code D, compute milliseconds as `51 + D × 1309 / 255`. Compute BPM as `round(60000 / milliseconds)` **before** rounding milliseconds for display. Rounding milliseconds first disagrees on slots 10, 18, 28, 64, 72, 74, 82, 84 and 85.

| Slot | Raw code | BPM in image | BPM after early millisecond rounding |
|---|---:|---:|---:|
| 10 | 13 | 510 | 508 |
| 28 | 62 | 162 | 163 |
| 72 | 34 | 266 | 265 |
| 85 | 17 | 434 | 435 |

This establishes a display fit for the available images. It does not establish how the app quantizes a typed tempo, handles taps or transmits CC4 and CC36. Slot 2 displays 1176 BPM with the delay switch dark. A bypassed effect can still have a visible tempo.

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

The **Time** pointer follows a different curve. Slot 1 shows approximately −7° at raw 78. A linear sweep across 0–255 predicts about −52°. A two-line empirical fit gives a mean absolute deviation of 0.58° and maximum of 1.70° over the 38 distinct observed codes.

```text
D ≤ 134    angle = −135 + 219 × D / 134
D > 134    angle =  135 − 51 × (255 − D) / 121
```

The bend is inferred between observed codes 131 and 148. No codes above 187 were available. Use this only for visual calibration. Do not change MIDI or file serialization based on pointer angles.

### WMI Connect and bridge conditions (H01–H04)

[WMI-1 manual 1.0](https://hughes-and-kettner.com/?jet_download=a557e92fee3f850c571b2e31635fbf419291da76), pages 5–11, distinguishes several states that a single connection light cannot express.

- Access point mode works without a router. The factory network name suffix uses the last six MAC characters. The module and network labels may be changed. A label alone is insufficient for identifying a previous backup.
- If an existing client network is unavailable, the manual describes temporary open access point recovery. AP and Client flash **together** for this mode. They flash **alternately** for WPS. A temporary open network has no password protection. Device provisioning and reset were not attempted.
- The WPS/TCP lamp flashes while waiting for router enrollment. A steady lamp indicates a TCP connection. The Data lamp indicates traffic. These are distinct from decoding a valid amplifier response.
- After enrollment the manual allows **at least 60 seconds** for WMI Connect discovery. A failed short passive scan during setup is insufficient evidence that the device is absent. The [Deluxe 40 connection panel](midi.md) now offers a cancellable 65-second **Listen after WPS** window. This listens for announcements without starting enrollment. Switching modes can require changing the host Wi-Fi network.
- MIDI In 2 accepts an external foot controller. The manual also illustrates a processor inserted between amp MIDI Out and WMI In 1. A processor that filters SysEx could leave program changes working while breaking bank reads. Test each path separately.

[WMI Connect 1.2.0](https://apps.apple.com/us/app/wmi-connect/id962663398) ties the current network label to network and location permissions. Its screenshots distinguish the selected module's address and name from the connected network, show separate AP and client settings, and include both a Done control and an Apply control. Actual commit timing, messages and persistence are unknown. There is no evidence here that OpenMeister40 needs location permission for manual host entry.

The [firmware 1.16 report](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/docs/wmi-1.md) supplies additional third-party observations. Its reported 11.1 ms median is for byte echoes, while a footswitch preset block took about 120 ms. The report mentions bridge buffering until the next client transmission and an idle disconnect near 30 seconds. These are three different timing measurements. Test delayed and batched responses, an unchanged value producing no reply, and a program change followed by effect switches before the full value block. Neither a TCP echo nor a missing control report proves an edit was applied. The report does not establish how the official app arms a store or configures the bridge.
