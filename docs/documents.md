# Opening memories from other applications

[IncomingMemories](../lib/storage/incoming.dart) accepts files after the Deluxe 40 catalog opens. Opening a document creates an independent local record. The editor remains on its existing draft. Choose the new entry from Library. Identical library names are permitted. Removing or changing the original file does not edit that record.

## Apple hosts

The [iOS scene delegate](../ios/Runner/SceneDelegate.swift) handles both initial connection URLs and later opens. The [macOS application delegate](../macos/Runner/AppDelegate.swift) receives document URLs from Finder. Both reference the same [Swift receiver](../apple/MemoryDocuments.swift).

GM40Remote 1.1.1 (build 25022702) declares `.gm40memory` as
`com.de.synergetik.GM40Remote.gm40memory` with MIME type
`application/gm40remote` in its installed `Info.plist`. OpenMeister imports
that type as an alternate viewer on both Apple platforms. It supplies the
same MIME type when sharing a memory archive. This metadata check does
not establish delivery to the official app or successful re-import.

The receiver accepts local file URLs only, uses temporary security-scoped access when granted, and reads the file on a worker queue. iOS requests a copy instead of editing files in place. This supports the system’s Open In mechanism for documents. There is no general share extension. If a provider advertises only an unrelated type, use Library → Import. On Apple hosts use the same picker to import a raw SysEx bank.

On macOS, closing the window or choosing Quit waits for Dart to acknowledge queued documents one at a time. Reopening the app or opening another document cancels the pending quit. After 15 seconds without progress the app quits anyway. Check Library for missing imports before reopening files.

## Windows

OpenMeister can take one or more local filenames at startup or accept files
dropped into the running window. Choose the executable with **Open with**
or launch it directly with the filenames. A second launch of the same
executable [forwards filenames](../windows/runner/single_instance.cpp)
to the running window. If using a different installation, drop files onto
the running window instead. The runner
does not register a default handler or replace an existing association.

| Editor | Accepted extensions |
| --- | --- |
| OpenMeister | `.gm40memory`, `.gm40`, `.gmp`, `.syx` |

The extension check ignores case. A SysEx report must be a complete bank
for the chosen model. A [single text preset](text-bank.md) lacks a reliable
model identifier. Confirm that the source targets the Deluxe 40 before importing.
The two upper Power Soak settings have different wattages on other models.

The [runner](../windows/runner/document_receiver.cpp) queues up to 128
paths. It waits for Dart, reads a single file on a worker, delivers the
basename and bytes, then waits for acknowledgment. It rejects device paths,
alternate data streams, mapped network volumes, reparse points, offline
placeholders, empty files and files over 4 MiB. Copy a cloud document to a
local folder first if it cannot be opened. Errors do not cancel later files.
The in-app picker remains available.

## Other hosts

Android handles VIEW and SEND content URIs, accepting both
`application/gm40remote` and the earlier `application/x-gm40memory`.
Availability in the Android chooser depends on the provider’s MIME type.
[Linux](linux.md) keeps `application/x-gm40memory` and declares
`application/gm40remote` as an alias. The GTK runner accepts local files.
Both hosts accept a Deluxe 40 memory or a complete Deluxe 40 SysEx bank.
On the web, use the in-app file picker. The picker can also open text banks
and individual presets on all targets.

## Native bridge contract

On the `org.openhkamp.openmeister40/documents` method channel, Dart installs its listener and invokes `ready`. Native hosts can then drain pending documents with `open` (file data) or `error` (displayable string). Do not send paths, security-scoped URLs or Android content URIs into Dart. Read at most 4 MiB per document and deliver in order. Reject larger files even when the provider reports an incorrect length. Dart validates the file against the selected editor’s model and format before adding it to the catalog. Received SysEx banks remain read-only backups. No document action sends MIDI.

## Verification

Run `flutter test test/windows_incoming_test.dart test/windows_documents_test.dart`
to simulate Windows delivery and check the on-disk result of the editor's
startup fixture. Compile [the path policy](../tool/check_windows_documents.cpp)
with a C++17 compiler and assertions enabled. The
[Windows smoke test](windows-smoke.md) with `-TestDocuments` targets actual
launch and persistence. Separately check Explorer drag and drop, a filename
containing spaces and Unicode, concurrent launches, a disconnected drive,
and closing the app during import. A successful command-line launch alone
does not prove drag and drop or file associations.

Run `flutter test test/incoming_test.dart` to simulate Deluxe 40 native calls on Android, iOS, Linux and macOS. The Deluxe 40 test covers startup handshake, ordered receipt, failure recovery, size limit, invalid data, immutable backup import and catalog reopen. Simulated method calls do not prove OS association, provider permissions or native delivery.

For native checks, use a temporary profile containing a named draft, then open a synthetic .gm40memory with the app closed and again with it running. Check for one new record per open, unchanged draft and unmodified source bytes. Repeat with a damaged document, then open a valid one. On iOS check local Files and a downloaded iCloud document. On macOS open several files together in Finder. Check with and without other handlers installed before claiming official app coexistence.

On a Mac with Flutter's macOS artifacts cached, run this standalone check for cold and warm delivery, mixed-case extensions, unrelated files and oversized input. It exercises the actual Swift receiver and Flutter standard codec using a local messenger.

```sh
sdk="$(cd "$(dirname "$(command -v flutter)")" && pwd -P)/cache/artifacts/engine/darwin-x64/FlutterMacOS.xcframework/macos-arm64_x86_64"
check="$(mktemp -d)/check-documents"
xcrun swiftc -F "$sdk" -Xlinker -rpath -Xlinker "$sdk" \
  apple/MemoryDocuments.swift tool/check_apple_documents.swift -o "$check" && "$check"
```
