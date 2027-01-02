# Connecting a GrandMeister Deluxe 40

Choose **Connect amp** above the editor. In Chrome, allow MIDI access. The status bar stays visible in both APP and AMP memory. The app selects a single eligible interface or opens the picker if it needs your choice. Initial checks only read the amp. **Deluxe 40 connected** and a firmware version confirm two-way communication. For [read-only monitoring](device-controls.md#read-only-session), leave Live off and avoid PRESET and A–D, mute and other direct actions. Open the preset list and choose **Preview** for local browsing.

If a selected port disconnects or the wired amp stops replying, the bar and MIDI settings show **Retry 1/3 in 5s**. Each countdown starts after the previous attempt fails. **Disconnect** cancels the retries. If you see **Connection lost** after the third retry, check that the interface OUT goes to the amp IN and the interface IN goes to the amp OUT/THRU. Choose **Retry** to try again immediately.

**Manual setup.** Start offline. Open **Global Settings → Midi channel → MIDI connection**. On compact screens, with enlarged text or while connected, select **MIDI connection** directly in **Global Settings**. Select **Find MIDI devices**, then choose the input from the amp and output to it. They can be two directions of one device or separate endpoints. The plugin requests Web MIDI including SysEx on supported browsers. Use a secure browser context. Direct WMI TCP and UDP sockets are unavailable on web.

**Connect MIDI** and **Connect WMI-1** authorize read requests and reconnect attempts for that route. A connected port only means that a driver or TCP socket opened. Check for a valid response before trusting the amp state. Disconnect to cancel reconnect attempts. The simulator has no physical outputs.

## Browser messages

OpenMeister checks for Web MIDI without requesting access at startup. Choose **Connect amp** or **Find MIDI devices** to request MIDI and SysEx permission. You can edit, import and export APP presets without MIDI.

| Message | What to do |
| --- | --- |
| Web MIDI unavailable | Use desktop Chrome for amp control. **Learn more** explains how to connect. |
| MIDI access blocked | Choose **How to allow**. Allow MIDI in the browser’s site settings, then choose **Retry**. Save edits before reloading. |
| Couldn’t start MIDI | Check the MIDI interface and choose **Retry**. |
| No MIDI devices found | The browser granted access but found no devices. Check the USB connection and try again. |

If the editor itself cannot open, follow the startup message. Enable JavaScript and site storage, use HTTPS and a browser with Web Locks. If another tab has the editor open, save your work there before closing it. The waiting tab starts automatically.

## Verified wired controls

On every platform, select the same two-way interface for both directions. The driver must report a serial device with exactly one input and one output. This classification can include virtual or wireless devices, particularly in browsers. Confirm the physical wiring yourself. After the requested edit-buffer reply, the transport sends one universal identity inquiry (`F0 7E 7F 06 01 F7`). Both requests need driver completion and matching replies. An unsolicited identity or echoed request cannot enable controls. **Firmware** in Global Settings shows the reported version. The response identifies a model, never a particular unit.

If Live reports a channel mismatch, set **APP MIDI channel** to the amp’s receive channel. **APP Omni mode** controls incoming messages only. Changing either APP setting leaves the amp’s own configuration alone.

**Read current tone** turns Live off. Power Soak stays locked until the amp confirms its settings again. Choose **Read amp settings** to check immediately.

After an external preset change on a verified wired connection, OpenMeister checks the live tone, identity and settings again. Live stays off. If you have an unsent AMP draft, the editor keeps it until you choose **Read current tone**.

If **Amp unconfirmed** appears, choose **Retry** to request the current tone and check the model again. If Retry is unavailable, check both ports under **MIDI settings**. A MIDI setup change during startup or after identification can trigger one fresh panel and identity check on the same interface after discovery settles. The check preserves local drafts. **Local draft kept** means the editor is still showing unsent changes. Choose **Read current tone** to replace them with the amp’s tone. Live stays off and no commands are replayed.

On an eligible wired connection the editor requests settings after five seconds without a fresh settings report. Choosing a local Store destination allows these checks to continue. Physical Store on any channel, a pending write review or an active operation pauses them. A two-second polling timeout drops Live and model confirmation. If Store blocks checks, [connection recovery](session.md#connection-recovery) can expire the old identity without releasing the Store interlock. A conflicting model reply requires manual review. Split ports and recognized wireless links support monitoring only and skip the automatic identity inquiry.

A [wired series](commands.md) on one Deluxe 40 with firmware 1.16 exercised 25 of 25 manual controllers, including a separate diagnostic for CC 30. The [21 Live controls](../lib/midi/live_controllers.dart) include all four preamp channels through CC 31. Enabling Live requires a current panel and a separate opt-in. Preview, routing changes and disconnect revoke it. Reconnection never enables Live automatically.

**Audition APP slot** starts immediately on a verified wired route with Live enabled. OpenMeister refreshes configuration before sending. It sends the channel first, omits Resonance and Presence when global EQ is enabled and requests the panel afterward. The earlier wired 19-command sequence used global EQ and CCs throughout. The full sequence with [native levels](protocol.md#native-levels) and Delay Time has been tested only with a simulated amp. Audition can change volume and leave partial changes after interruption. It sends no Program Change, mute, pedal, Power Soak or Store message.

## Wiring and external controls

Use a bidirectional interface that passes long SysEx messages intact. With equipment powered down, route the interface output to MIDI In on the amp, and MIDI Out/Thru on the amp back to the interface input. Check DIN connector compatibility in the amp manual before connecting. Avoid MIDI software thru, which could create a loop. OpenMeister ignores other sources and never automatically forwards the selected input back to its output.

For the WMI-1 route, the [WMI-1 manual 1.0](https://hughes-and-kettner.com/?jet_download=a557e92fee3f850c571b2e31635fbf419291da76) describes the physical setup on pages 2–5. Use WMI Out to amp In, amp Out to WMI In 1, and optional FSM-432 Out to WMI In 2. The latter is the controller connection, independent of the computer. Leave expression pedals connected to the foot controller. See [parameters](parameters.md) for controller assignments. The physical footswitch can still change the amplifier even while OpenMeister monitors without writing.

## Independent WMI-1 path

[WMI Connect](https://apps.apple.com/us/app/wmi-connect/id962663398) 1.2.0 (Apple ID 962663398, August 10, 2026) lists iOS 15.6 as the minimum in the [current metadata](https://itunes.apple.com/lookup?id=962663398&country=us), while the descriptive copy mentions older iOS versions. Its four listing images show Wi-Fi status, device selection, access point and home network modes, network settings, and resettable MIDI message counts. The lookup and four JPEGs are hashed under `.research/midi/`. No app binary or on-device behavior was examined.

The connection panel counts logical messages received and sent on each route. Echoes and background queries are included. The sent count increases when the driver or socket write completes on the current route. It does not confirm an amp response. WMI counts only reassembled CC, program change and SysEx input. **Reset counters** affects only the local display. Counter equivalence to WMI Connect has not been measured.

The [manufacturer](https://hughes-and-kettner.com/product/wmi-1/) describes an iOS workflow. The manual shows WMI Connect bridging an iPad connection, direct access point mode and a home network mode using WPS. The manual identifies TCP but does not publish a complete transport specification. No copy of WMI Connect is bundled. Its device provisioning, password, SSID and channel configuration are outside this implementation.

In the connection dialog, expand **WMI-1 setup and troubleshooting** for the following manual setup options. Opening the instructions starts no discovery. The [WMI-1 manual, pages 5–10](https://hughes-and-kettner.com/?jet_download=a557e92fee3f850c571b2e31635fbf419291da76) covers these controls.

- **Access point** — Join the module’s Wi-Fi in system settings. The factory network name ends in the last six characters of the module’s MAC address. Use the unit’s network key.
- **Home network** — If the module already belongs to your home network, join that Wi-Fi. For a new WPS enrollment, activate WPS on the router. On the powered WMI-1, hold SET for at least seven seconds. Release when AP and CLIENT flash alternately. Simultaneous flashing corresponds to a temporary open access point. Wait for a steady CLIENT light, then join the router’s Wi-Fi.

1. Close WMI Connect or any other application that owns the link. Allow local network access.
2. Choose **Find WMI-1 on Wi-Fi** for a quick 4.5-second listen or **Listen after WPS** for 65 seconds. The manual allows at least one minute for discovery by WMI Connect after enrollment. OpenMeister shows matching announcements as they arrive. **Stop listening**, choosing a result or closing the panel releases the listeners. Selecting a device fills the host and port fields only. Verify the address, since announcements are unauthenticated and other WiFly devices may be visible.
3. Alternatively enter a host and TCP port. A [third-party hardware report](https://github.com/markovcd/HughAndKettle/blob/300fe04267a3da2146e0241004d6a82a0c2841a8/docs/wmi-1.md) observed 192.168.1.1 on the unit's own network and port 1470. A router may assign a different address. Only use a trusted network.
4. Choose **Connect WMI-1**. Wait for an amp response. If a connection fails, disconnect before changing networks. Passive discovery depends on broadcast delivery, firewall and platform permissions. Manual TCP entry avoids that dependency.

The report describes 110-byte WiFly announcements on UDP 48437 or 55555, with a big-endian TCP port at offset 8, firmware at 32 and an identifier starting at 60. The implementation interprets these fields conservatively, including a printable name limit of 32 bytes. TCP input handles running status, interleaved real-time events and fragmented SysEx. The report describes idle disconnects and buffered data. OpenMeister sends a configuration read every five seconds on a connected WMI route. This interval and request choice are provisional and may allow perceptible lag. Measure behavior on the physical unit before relying on real-time feedback.

## Engineering and assurance

- [flutter_midi_command 1.4.0](https://pub.dev/packages/flutter_midi_command/versions/1.4.0) and its six locked platform/interface packages carry BSD three-clause terms. The license and archive hashes were checked against the package archives. Preserve their notices in distributions. Direct TCP handling and beacon interpretation use published observations from the MIT-licensed report above. No third-party source was pasted into the transport.
- The plugin supplies complete raw MIDI messages. The app-facing driver normalizes input and output directions across Darwin/Android and WinMM/ALSA/browser implementations. Platform support in package source requires runtime validation per OS, particularly split ports, large SysEx and device IDs across unplug/replug. BLE scanning is not included.
- Wired retries require the same IDs, names, directions and port classifications. A changed ID needs manual selection. WMI retries use the same host and port. These identifiers cannot establish hardware identity.
- Ordinary sends accept validated read requests only. An opt-in wired Live session permits [listed CCs](../lib/midi/live_controllers.dart) and dedicated 256-step edits for Delay Time and 11 levels on the same verified route and APP channel. WMI-1 and other recognized wireless links remain monitor-only. Global Mute uses a one-tap permit even when Live is off. Use **Send** for staged pedal values and **Apply changes** for AMP routing. Global EQ, Global Power Soak and Power Soak levels apply directly with readback. Physical Store and Restore each require one confirmation and readback. In AMP, PRESET and A–D can send a checked Program Change directly with Live off. BANK only stages a bank. Use the [preset list](editor.md#browse-banks-and-presets) for a choice between local Preview and Recall. Arbitrary SysEx remains blocked. Driver handoff does not imply hardware acknowledgement.
- Run `flutter test test/wmi_scan_test.dart test/midi_permit_test.dart test/midi_test.dart test/midi_socket_test.dart test/session_socket_test.dart`. The fake driver covers routing, disconnect races, reconnect, controller filtering and guarded sends. The phone widget test covers layout and explicit selection. Injected sockets and a simulated clock check late WPS results, cancellation during binding, permission failure, the help panel and manual selection. Loopback UDP checks filtering and deduplication of synthetic announcements on ephemeral test ports. Loopback TCP tests cover segmented messages, a simulated bank read and reconnect without replay. No physical interface, WMI-1, pedal, amplifier, broadcast reception or official app interoperability is certified by these tests.
- Local evidence in `.research/midi/` includes the WMI manual (SHA-256 `d3c3dfdf2fbbc7d5e124fc31c6c2b61e3d7b61fc818023e7d9c7c5714be0a35e`), report revision and license, package metadata, archives and `SHA256SUMS`. Keep these files private.

### One-time hardware actions

Creating a [write plan](../lib/midi/guarded_write.dart) copies the requested bytes into immutable lists on a specific open route. Preparation sends nothing. A direct action such as a PRESET step or an explicit list choice can authorize one recall after checks. The app cancels a dismissed proposal and closes the permit in a `finally` block after verification. The transport enforces payload and connection scope. Consent and backups are application responsibilities. The normal read and opt-in live edit methods cannot invoke this path.

- **[Recall and Power Soak](device-controls.md#recall-and-power-soak)** require full status before and after dispatch. Recall needs two matching tone replies at the requested slot. Power Soak needs one reply with the selected step. Incoming echoes cannot complete either operation.
- **Pedal emulation** sends the staged CC 7 or CC 20 value when you tap **Send**. The physical tests used MIDI messages without pedals. At 127 the reported Volume or Gain could differ from the initial level. Exact pedal position is unavailable.
- **Global Mute** uses CC 9. **Edit amplifier settings** can change only MIDI channel and Omni. Both require a fresh 16-byte configuration report, a matching preflight read and a verified return. The shorter format cannot authorize either change. Routing edits retain mute, MIDI Learn and both global modes. [Global mode edits](settings.md) preserve routing and change only one flag at a time.
- **Store and restore** require two matching bank reads and a protected backup. The confirmation lists any changes to stored Power Soak by slot. A reserved-bit mismatch blocks the entire proposal. The approved messages address changed slots in increasing order. OpenMeister checks the full bank before transfer and reads each destination again before writing. Positive ACK, slot readback and final bank verification are separate checks. See [device controls and recovery](device-controls.md).

The permit consumes each frozen message before driver handoff. A mismatch, concurrent write, Store arm, route change or disconnect invalidates approval. Reconnect never replays writes. Check the amp after an interruption because a message already sent may take effect.

One wired amp passed a [single-slot restore](command-replay.md#store-and-restore-replay) and a [full 128-slot restore](verification.md#full-bank-restore). Tests with simulated devices cover stale approvals, disconnection, changed setup, damaged messages and retry prevention.

### macOS CoreMIDI integration

After `flutter build macos --debug`, run `tool/coremidi/check.sh` on the build Mac. This separate headless Flutter engine links the debug build's actual MIDI plugin. The host creates a temporary pair of virtual CoreMIDI endpoints and passes its UUID-based name and exact endpoint IDs to Dart. The test fails if it cannot find that pair. It never selects a fallback interface. The host recognizes only three read requests.

On macOS 27.3 (26C62), Apple silicon, Xcode 27.3 (27C47), the harness passed discovery, duplex connection, three byte-exact request echoes, decoding a synthetic 4,108-byte reply in 24 native fragments, checking all 128 slot markers, and detecting virtual unplug without a manual scan. The temporary app logged a sandbox extension warning and exited successfully. This exercises CoreMIDI through the genuine driver in a test process. The virtual harness does not establish release-app sandbox behavior or support for source-only ports. A [separate wired series](wired-evidence.md) verified physical replies through one bidirectional interface.

### Browser adapter

Run `flutter test --platform chrome test/browser/web_midi.dart test/midi_test.dart`. The browser-specific fixture installs a temporary JavaScript MIDI-access double in its own test frame, registers the actual Web MIDI plugin, checks that it requests SysEx, and checks startup identity, a bank read, opt-in Live CC and native Delay Time delivery, and revocation after disconnect. This does not invoke real permission prompts, OS MIDI drivers or physical ports. Chrome test execution is separate from testing a deployed HTTPS site.
