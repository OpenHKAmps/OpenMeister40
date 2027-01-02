# Amplifier sessions

`AmpSession` owns one edit buffer and one optional 128-slot bank snapshot. The APP library and the AMP monitor have separate sessions. The host owns the route and forwards one complete MIDI message at a time. The synthesised amplifier in `lib/session/simulated_amp.dart` has no transport access.

## Modes and safety

| Action | Offline | Simulator | Physical, initial | Physical, live enabled |
| --- | --- | --- | --- | --- |
| Edit a parameter | Local draft | CC, native level or Delay Time to model | Local draft | Listed controls only, others local |
| Select a slot | Local selection | Program change to model | Checked recall or local Preview | Checked recall or local Preview. Both end Live. |
| Load a preset | Local draft | Model buffer | Local draft | Local draft |
| Store or restore through session | Refused | Model bank | Refused | Refused |
| Refresh, bank or config query | Unavailable | Model replies | Read requests | Read requests |

The APP catalog and confirmed transfers are separate. [Panel navigation](editor.md#browse-banks-and-presets) can issue a checked Program Change even with Live off. Preview keeps panel steps local. Check the physical Store light first. The editor blocks Program Change if it detects armed Store.

### Wired MIDI beta

Every physical route starts with monitoring and reads. All platforms use the same [duplex MIDI requirements](midi.md#verified-wired-controls). The [transport](../lib/midi/transport.dart) requires a solicited panel and [matching GM40 identity](protocol.md#identity-and-route-qualification). A startup port notification can trigger one fresh check after discovery settles. After identification and startup reads, an idle session requests missing settings once per connection. A timeout leaves the tone available and permits manual retry. A matching model cannot authenticate the physical device. Split ports and recognized wireless links remain read-only for physical GM40 operation.

Live covers [21 controls](../lib/midi/live_controllers.dart). [Eleven levels](protocol.md#native-levels) and [Delay Time](protocol.md#native-delay-time) use 256-step native writes, including Revert, Redo and APP Audition. The remaining controls use CCs. Live requires explicit opt-in, a current panel, an idle session and no observed armed Store. A full settings report with AMP Omni off and a different receive channel blocks or revokes Live. A tone refresh or compact report cannot lift a known mismatch. This check also applies to mute and pedal commands just before sending. Recall and Power Soak require positive receiver confirmation.

CC7 and CC20 send a staged value on **Send**. CC9 is a direct toggle. Select a level to send CC30 directly. A panel recall or **Recall N** in the list sends Program Change. Both require panel readback. Neither is a Live edit. [Global EQ and Global Power Soak](device-controls.md#sound-and-settings) apply immediately. Volume can change even without a power command. The [guarded transfer workflow](protocol.md#asynchronous-store-and-restore) handles approved stored-slot operations independently of Live and allows reviewed changes to stored Power Soak. It rejects changes to opaque bits.

Each native driver write has an eight-second deadline once it reaches the front of the queue. An expired handoff retires the route and cancels queued output. Already delivered bytes may have taken effect. If Live ends with edits still in flight, the editor discards their optimistic status and requires another panel read. Store cannot capture a pending edit.

An outbound error, disconnection, route change, APP MIDI channel or Omni change, incoming Program Change, local or physical Store arming, slot preview or loading a local preset revokes Live. Switching between APP and AMP also turns Live off. The absence of an arm indication does not establish that Store is off. Wired measurements describe supervised command tests on one GM40 reporting firmware 1.16. No general hardware validation of a distributed binary is implied.

### Monitor drafts and Revert

Enabling Live returns the controls to the last observed amp values. It sends no Monitor edits. Save a draft to APP first if you want to keep it. Preview keeps incoming knob reports separate from the stored tone while still tracking pedals, mute, Store and program announcements.

Review **Revert** before applying it. Returning to the original amp channel can require restoring edits cached on that channel, even when the current channel shows the same value. Changing channels alone does not include global Resonance or Presence in Revert. In Live, Revert and Redo use the same native or CC path as the original edit. They can stop partway if the route or EQ mode changes.

### External program changes

A matching stored preset can differ from the [live EQ and Power Soak](verification.md#global-eq-across-recalls). An incoming program number identifies the announced slot only. A cached or forwarded stored record cannot make the panel current or authorize Store.

After an accepted program announcement on an idle, previously identified wired route, the editor waits 200 ms to combine rapid changes. It requests the edit buffer for the latest announcement, checks the address, then rechecks identity and settings. A settings poll, Compare or local Store selection can delay this read. A program on another MIDI channel can prompt a check without selecting its slot. A conflicting address clears the known slot for Compare and Store and requires manual refresh. An unsent draft, physical Store, a transfer or a route change blocks the automatic read. No program, EQ or power command is sent. Live stays off. The [session](../test/wired_recall_power_test.dart) and [browser](../test/browser/web_midi.dart) tests use synthetic MIDI.

### Connection recovery

The [retry clock](../lib/midi/retry.dart) waits five seconds after each failed attempt. A dropped port and an unanswered wired panel share a limit of three automatic retries per outage. Reopening an interface alone does not reset an outstanding identity check. A verified reply resets the count. **Retry** starts a fresh cycle and **Disconnect** cancels it. A discovery notification cannot restart a stopped cycle. Denied permissions and conflicting identities require user action.

An idle verified connection checks settings every five seconds. A missed reply can clear identity even during local Store selection. Physical Store on any channel pauses these checks. If Store remains armed locally or on the amp for 20 seconds without fresh status, the app clears the old identity and keeps the Store interlock. This timer skips an active transfer. After release the app can check the connection again. Recovery never resumes Live or repeats a write.

A speaker-jack change invalidates the last wattage. When idle and free of drafts, the app can reread the panel and settings. A status flag alone cannot identify the new wattage. These recovery paths have [synthetic coverage](../test/wired_session_test.dart).

## Mute evidence

`reportedMute` distinguishes explicit on or off feedback from unavailable or stale evidence. The session keeps the last configuration separately. After a channel or volume change, a previous physical ON indication becomes uncertain. A CC echo alone cannot establish the new state. Fresh status restores the indication. A tap requests the opposite of the displayed state. Fresh settings can satisfy that request without a write. An interrupted command leaves mute uncertain until fresh feedback arrives.

Manual §8.3 describes automatic release. In a wired experiment the mute bit remained set after CC57 and CC31 and after reconnection following the channel change. A separate native volume restore was followed by an explicit mute-off report. The simulator retains mute on both CC changes and starts unmuted on creation. Synthetic recall rules are independent assumptions. The [mute tests](../test/gm40_mute_test.dart) exercise both the simulated and monitored paths. No result establishes physical knob, restart or audible behavior.

## Effect indicators during monitoring

One wired Deluxe 40 reported a Reverb level sweep without a bypass message. The reported Reverb knob check produced 19 command `0x04` reports for parameter 29, ending at native value 42 after starting at zero. No separate switch report accompanied that sweep. In both four-byte configuration payloads byte 1 was zero. Byte 3 bit 1 changed, consistent with the candidate modified flag. This observation establishes a level change only. It does not establish the audible result or validate the bypass flags.

Moving Modulation Intensity, Delay Level or Reverb to a nonzero level in the editor enables the effect. Moving it to zero switches it off. Live sends the level first, then the paired switch only when needed. Switches can bypass effects without moving their knobs. Incoming hardware reports never trigger a control write. [Wired tests on firmware 1.16](verification.md#wired-effect-bypass) showed that a level CC alone left bypass set for all three effects. The paired editor commands cleared it.

On a verified wired route, a native level report can disagree with an earlier switch indication. After 250 ms of quiet, the editor waits for any pending settings read and requests one status report for all affected effects. A fresh four-byte reply supersedes older switches for those effects only. A newer switch cancels its own check. A route change or Store cancels the batch. The delay is an editor choice.

The editor uses three distinct kinds of information during monitoring.

| Evidence | Display rule |
| --- | --- |
| Direct switch input or local choice | Preserve the latest switch through level changes and panel refreshes unless the corresponding status check resolves it. An enabled switch can coexist with a level of zero. Fresh full status can correct an Audition switch that received no feedback. |
| Configuration mute | In the absence of a direct switch, a set mute flag suppresses the indicator. Clearing it returns to level inference. The [four-byte masks](settings.md#exact-field-limits) were isolated on a wired GM40. The compact mapping remains provisional. |
| Level alone | Infer off at minimum and on above minimum. The level and switch pairs are modulation 1/52, delay 28/53 and reverb 29/54. Native value 1 projects to CC 0, so inference uses the native value. |

A program recall or route reset discards prior effect switch and bypass evidence. A stored preset has levels only. Offline APP drafts keep independent switch selections for Audition. The session exposes the display basis through `effectIndicatorSource` and the native level through `rawValues`. Updating an indicator sends no command and never unmutes the amplifier.

[Store](commands.md#store-and-recovery-boundaries) uses explicit switches first, then mute flags from a full settings report. A provisional compact flag can suppress an indicator but cannot erase a level. The editor never projects Global Mute into the preset.

[Regression tests](../test/session_effects_test.dart) exercise synthetic reports with the same count and endpoints as the knob check. The intermediate test values are synthetic, including native value 1. The tests also check explicit toggles, configuration mute flags, route changes and silent monitoring with a fake Live sender.

## Wired Reverb feedback

An earlier supervised wired test used the CC Live path to send channel 1 CC29 value 20 (`B0 1D 14` in hexadecimal). A matching CC returned 11.854 ms after transmission and a parameter 29 report with native value 40 arrived at 117.763 ms. A separate diagnostic SysEx change restored native 42 and panel readback matched. These host intervals describe one exchange. The CC echo alone cannot confirm the amp’s native state. The diagnostic return is separate from Live and is never an automatic retry or rollback.

[Live feedback tests](../test/live_feedback_test.dart) reproduce the relative timing with a virtual clock and fake driver, including duplicate echoes, delayed low-bit corrections and loss of the wired port. Matching seven-bit feedback preserves all 256 native values in the synthetic sweep.

## Confirmed single changes

[PhysicalOperation](../lib/session/physical_operation.dart) and the [transport permit](../lib/midi/guarded_write.dart) provide a separate path for one confirmed change. A panel report is required on the selected route. Local previews and failures invalidate the panel. Preparation freezes the exact bytes without sending them. A Global Mute tap authorizes at most one CC 9. A single-use permit still checks direct actions. A route change, intervening panel update or observed Store indication invalidates the proposal. Dispatch revokes Live. No automatic retry follows a timeout or mismatch.

| Change | Required feedback |
| --- | --- |
| Emulated pedal input (CC7 or CC20) | No separate position readback. Report driver delivery only, never infer position from Gain or Volume. |
| Mute | Fresh configuration report with matching global mute flag |
| MIDI channel or Omni | Known four-byte configuration before the change. All persistent bits in the new report must match the expected state. If the confirmed values change APP routing, the editor clears old pedal positions and any partial delay adjustment. |

A matching report shows agreement with the protocol model. It cannot prove audible mute, physical load, safe volume or the absence of a concurrent Store press. Never assume a timeout means a write did not take effect. Read the panel again before deciding on recovery. The [operation tests](../test/physical_operation_test.dart) exercise synthetic replies and an in-memory driver. No physical device has been exercised by these tests.

## Synchronization and backup

- The editor accepts CC and program events on the selected MIDI channel, or all channels when APP Omni is enabled. The transport still monitors Store and program announcements on other channels to invalidate unsafe permissions. SysEx uses its own device discriminator. Input does not trigger forwarding.
- `requestBank()`, `refresh()` and `requestConfig()` serialize requests and coalesce concurrent requests for the same reply. Each waits for both driver handoff and a matching report. Each has an eight-second default deadline, an engineering choice. [One wired capture](probe-analysis.md#observed-gm40-read-timing) measured about 1.34–1.37 seconds per full bank. It establishes no worst-case deadline. Inspect `error` after completion. The wire protocol provides no transaction ID to distinguish delayed matching replies.
- A bank report must decode in full before the snapshot changes. `bankDump` retains the complete received frame, including unassigned bytes. `rawBank` retains known SysEx fields. `bank` projects these into CC values for editing. Use the original frame for exact comparison and rollback. A new route clears this in-memory cache. Persistent backups belong in the catalog.
- The model preserves channel-local gain, volume, EQ and boost across channel changes, shares effects and starts with synthetic presets. The gain of each synthetic preset equals its zero-based slot. This is test data. Effect switches are inferred at recall from nonzero levels. The model returns long-format global mute and effect bypass masks. It does not simulate audio, pedal curves or physical timing.

## Evidence and tests

The amplifier manual sections 2 and 8 and the [HughAndKettle observation log](https://github.com/markovcd/HughAndKettle/blob/main/docs/wmi-1.md) informed controller handling, channel sharing, CC4/36, CC16 and CC80. See [parameters](parameters.md) and [protocol](protocol.md) for evidence and limitations. CC4/36 pairing and the CC16/80 interpretation remain third-party observations. Wired pedal emulation and channel checks are summarized in the [command ledger](commands.md).

Run `flutter test test/session_test.dart test/session_socket_test.dart`. The latter uses a loopback TCP listener, an emulated bridge with echoes and interleaved real-time bytes, and the synthetic amplifier. It tests the actual socket, stream parser, transport and session code, without contacting a WMI-1 or a physical MIDI port.

## Artist library rehearsals

Place the [pinned libraries](../tool/gm40_sources.txt) under `libraries/` in the [local research root](research.md#local-research-root) selected by `OPENMEISTER_RESEARCH` (default `.research`). Run `flutter test --no-pub tool/rehearse_artist_banks_test.dart`. The suite verifies each input's SHA-256 digest, converts it to a synthetic bank, restores it into a fresh simulator and recalls every program. It checks the projected raw values through another library conversion. Finally it edits one gain value, verifies that only the selected slot changed and restores the original simulation snapshot byte for byte.

All 13 libraries passed, covering 1,664 slots. This establishes internal consistency after projecting the manufacturer's archives into our model. It cannot verify whether the official app or physical amp interprets those fields identically.

## Audition and comparison

**Audition APP slot** in Global Settings loads the APP edit buffer directly into the simulator. On a physical connection it requires Live and starts immediately. It can change volume. The editor reads full settings, sends channel first and effects levels before bypass switches, then requests the edit buffer and turns Live off. It sends no Power Soak, mute, program change or preset write. Before each Presence or Resonance change the app checks that EQ is still local.

With global EQ indicated, an earlier wired 19-control CC sequence omitted CC24 and CC25. The [offline analyzer](../tool/analyze_setup.dart) checks 19 echoes, 11 native reports and two matching panel reads. Mid and Treble low bits changed alongside Reverb. Separate diagnostic restores returned all three fields to baseline. The 21-control local-EQ variant still needs hardware checks. The updated native Audition sequence has [simulated coverage](../test/wired_audition_test.dart) only. A partial audition can leave a partially changed sound. Never replay it automatically.

[Compare](editor.md#compare-presets) keeps a temporary reference separate from the panel and the bank. A late slot reply is ignored after an edit, cancellation, memory switch, program change or disconnection.

On reconnect, Compare can use the last explicit AMP backup for that port pair when a known slot has changed. An imported file or a backup made during transfer review cannot replace that reference. Verify the connected unit because ports can be reused. For a changed slot, hold Store with Compare on to restore the earlier sound. In Simulator this happens immediately. Transfer also replaces the simulator bank immediately. Use Compare first to inspect differences. Physical Store requires one confirmation after paired reads. With Compare off, you can copy the stored AMP tone into APP. See [audition tests](../test/audition_test.dart) and [workstation tests](../test/workstation_test.dart).

## Session safety tests

The [safety tests](../test/session_safety_test.dart) use synthetic replies and temporary catalogs. They cover late reports, stale panel state, hotplug and backup isolation. Two matching replies cannot prove freshness because the protocol has no transaction IDs. Keep stored-slot scan replies separate from interactive program announcements.

```sh
flutter test --no-pub -r expanded test/session_safety_test.dart test/session_test.dart test/device_workflow_test.dart test/physical_operation_test.dart test/audition_test.dart
```
