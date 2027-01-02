# Architecture

OpenMeister40 is a self-contained Flutter repository. The [entry point](../lib/main.dart) starts OpenMeister on macOS, Windows, Linux, Android, iOS and web. The Dart package is `openmeister40`. The desktop app uses `org.openhkamp.openmeister40`. [Desktop migration](desktop.md) describes access to development libraries under the original identity. Platform adapters handle storage, incoming files and MIDI. The direct WMI-1 client is built into the editor. See the [hardware policy](commands.md) and [historical verification record](verification.md).

## Deluxe 40 ownership

| Component | Responsibility |
|---|---|
| [main](../lib/main.dart) | Open the catalog before constructing the editor and show startup errors with retry. |
| [Remote](../lib/ui/remote.dart) | Route editor actions, file dialogs, settings, comparison and transfer confirmation. |
| [Workstation](../lib/session/workstation.dart) | Coordinate independent APP and AMP edit buffers, preserve source during armed copies and reconcile earlier backups. |
| [AmpSession](../lib/session/amp_session.dart) | Own one route, read deadlines, validated feedback, transient controls and optional explicitly enabled live changes. |
| [ToneEditing](../lib/session/tone_revert.dart) | Track the controls edited in one buffer, preserve their original values and reject stale Revert or Redo previews. |
| [PhysicalOperation](../lib/session/physical_operation.dart) | Freeze a recall, mute, power, settings or pedal request and check the route and session state again before sending. |
| [MidiTransport](../lib/midi/transport.dart) | Discover endpoints, connect paired ports or TCP, restrict outgoing commands and invalidate stale callbacks. |
| [Wired identification](../lib/midi/wired_check.dart) | Require a requested current panel and model reply, including driver completion, on one eligible duplex MIDI port. |
| [Live permit](../lib/midi/live_permit.dart) | Bind opt-in controls to a single route and channel. Check authority again when the queued message reaches the driver. |
| [Confirmed writes](../lib/midi/guarded_write.dart) | Freeze an ordered proposal. Enforce setup, matching bank, addressed preflight, checked acknowledgment and destination preservation rules. |
| [Device workflow](../lib/session/device_workflow.dart) | Freeze the source, verify two bank reads and direct replies exclusively to the active transfer. |
| [Transfer engine](../lib/protocol/transfer.dart) | Compare full frames, sequence changed slots and verify each readback. |
| [Recovery journal](../lib/storage/transfer_journal.dart) | Keep protected plan bytes and durable progress for fresh comparisons after interruption. |
| [Simulator](../lib/session/simulated_amp.dart) | Respond to requests and exercise the write model with synthetic data and simulated acknowledgements. |
| [Amplifier](../lib/amp/parameters.dart) | Define manual CC ranges and map between display, seven-bit MIDI and packed controls. |
| [Protocol](../lib/protocol/sysex.dart) | Parse and validate complete model-specific messages. Preserve reserved bytes in received records. |
| [Library](../lib/library/codec.dart) | Read and write keyed archives, retain source precision and metadata. Draft entries reference source slots until Save. |
| [Catalog](../lib/storage/catalog.dart) | Keep checksummed memory records, protected backups, active selection and order. A `CatalogRef` binds a dialog to the library key and the revision the user reviewed. |

## Data boundaries

The transport has two separate output paths beyond reads. Live uses an explicit controller set. The [Live permit](../lib/midi/live_permit.dart) constructs native frames for Delay Time and [11 level fields](protocol.md#native-levels) through dedicated methods. The general Live sender accepts only CCs. Confirmed operations use a short-lived capability for exact messages. Both are revoked by changes to connection evidence. See [command policy](commands.md) for the allowed operations. The test-only rehearsal transport rejects release builds and production drivers. The simulator never needs the physical transport.

The workstation handles one read-only recheck if an initial MIDI setup event invalidates identification. It waits for startup reads and port validation. A user edit, source change, Store selection, interruption or replacement route cancels the recheck. A reconnect always begins in monitor mode. Stored readbacks during a transfer go to the transfer engine. Unexpected stored records cannot replace the sounding panel. While the panel is unconfirmed, the faceplate hides stale status indicators.

A preset has three representations. The binary archive carries fractional values and names. The amp bank holds 128 packed 32-byte records. The editor keeps both seven-bit controller values and native preset fields. The [conversion layer](../lib/amp/conversion.dart) preserves unchanged low bits and distinguishes changes to modulation type and rate. The editor uses the native fields for dial positions, Show Values and comparison rings. Edits, Revert, Redo and Audition retain all 256 level steps in APP, the simulator and verified wired Live. Legacy hosts can still use the CC projection. Keep the original archive fields and the full raw bank wherever available. Exporting through a lower resolution format can lose details. Read the [conversion notes](parameters.md) before changing rounding.

Native storage uses application support files and atomic replacement. Web storage uses IndexedDB on the current origin. Memory contents use a versioned JSON envelope, Base64 archive, optional exact SysEx and SHA-256 corruption check. This is local storage without encryption or authentication. Conflicting revisions fail instead of silently losing the other window's changes. Export a separate copy before clearing browser data or removing the app.

The editor tracks the [amp-reported position](protocol.md#stored-and-live-data) separately from `slotKnown`. After model identification, the reported position can supply a comparison reference or the starting point for a deliberate [panel selection](editor.md#browse-banks-and-presets). It never selects an implicit Store target. See [editor replay](probe-analysis.md#editor-replay).

After reconnecting, Workstation uses the newest explicit backup with a matching route digest for comparison. The digest identifies the port pair or WMI address. The same route can lead to another amplifier. Imported banks and ordinary copies lack the capture record needed for this selection.

Treat an orange Compare warning as a difference to review. Hold Store with Compare inactive to accept the captured slot locally after confirmation. The inverse path goes through an explicit [review](device-controls.md) for physical destinations. Backups remain immutable. A port match never grants write authorization.

## Storage adapters

The [storage adapters](../lib/storage) use a dedicated catalog namespace and retain their [original MIT license](../lib/storage/LICENSE). They are included in this repository and require no other project checkout.

The independent protocol sources and licenses are listed in [protocol](protocol.md). Flutter package versions and hashes are locked in pubspec.lock. Direct dependencies include BSD-licensed MIDI, file selector, sharing, path, HTTP, crypto, Cupertino and Material libraries and the BSD-2-Clause IndexedDB shim. Use Global Settings → Version for packaged component notices.
