import 'dart:convert';

import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../library/codec.dart';
import '../library/text_bank.dart';
import '../protocol/sysex.dart';
import 'catalog.dart';

/// Parse the complete bank before allowing it into the local catalog.
Memory fromDump(Uint8List bytes, String name, {BankCapture? capture}) {
  final frame = GmSysex.decode(bytes);
  if (!frame.fromAmp || frame.command != 0x41) {
    throw const FormatException('Expected a full GM40 backup');
  }
  return Memory(
    Gm40Library(
      name: name,
      presets: [
        for (final preset in frame.bank) Gm40Preset.fromSysex(preset.values),
      ],
    ),
    backup: true,
    dump: bytes,
    capture: capture,
  );
}

/// The file picker dispatches by signature for SysEx and archive files.
/// Text formats have no reliable model tag and require an explicit suffix.
Memory decodeMemoryDocument(Uint8List bytes, String name) {
  if (bytes.isEmpty || bytes.length > 4 * 1024 * 1024) {
    throw const FormatException('Expected a nonempty memory up to 4 MiB');
  }
  if (bytes.first == 0xf0) {
    // A second export should not keep appending ".syx" to the title.
    final strip = name.length > 4 && name.toLowerCase().endsWith('.syx');
    return fromDump(bytes, strip ? name.substring(0, name.length - 4) : name);
  }
  if (name.toLowerCase().endsWith('.gm40')) {
    return Memory(
      TextBank.decode(bytes, name: name.substring(0, name.length - 5)),
    );
  }
  if (name.toLowerCase().endsWith('.gmp')) {
    final base = emptyLibrary(name.substring(0, name.length - 4));
    return Memory(
      base.copyWith(
        presets: [TextBank.decodePreset(bytes), ...base.presets.skip(1)],
      ),
    );
  }
  return Memory(Gm40Library.decode(bytes));
}

/// Produce exactly the bytes and suggested filename passed to the platform.
/// A library without the original report cannot be exported as a raw backup.
({Uint8List data, String name}) encodeMemoryDocument(
  Memory memory, {
  bool raw = false,
  bool textBank = false,
  int? singleSlot,
}) {
  if (raw && memory.dump == null) {
    throw StateError('No original SysEx backup for this memory');
  }
  final (data, extension) = switch ((raw, textBank, singleSlot)) {
    (true, _, _) => (memory.dump!, 'syx'),
    (_, true, _) => (TextBank.encode(memory.library), 'gm40'),
    (_, _, final int index) => (
      TextBank.encodePreset(memory.library.presets[index]),
      'gmp',
    ),
    _ => (memory.library.encode(), 'gm40memory'),
  };
  return (data: data, name: _suggestedName(memory.library.name, extension));
}

/// Keep generated names portable without changing the title in the archive.
/// Preserve the copy number or backup timestamp and distinguish long titles
/// that differ only beyond the filesystem's component limit.
String _suggestedName(String title, String extension) {
  var stem = title.trim().replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_');
  if (stem.isEmpty) stem = 'Memory';
  if (stem.startsWith('.') ||
      RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
        caseSensitive: false,
      ).hasMatch(stem.split('.').first.trimRight())) {
    stem = '_$stem';
  }
  final name = '$stem.$extension';
  if (utf8.encode(name).length <= 255) return name;
  final suffix =
      RegExp(r' (?:\(\d{1,9}\)|• \d{4}-\d\d-\d\dT\d\d_\d\d_\d\d\.\d{3,6})$')
          .firstMatch(stem)
          ?.group(0) ??
      '';
  final tag = sha256.convert(utf8.encode(title)).toString().substring(0, 10);
  final tail = '…-$tag$suffix.$extension';
  var available = 255 - utf8.encode(tail).length;
  final prefix = StringBuffer();
  for (final cluster in stem.characters) {
    available -= utf8.encode(cluster).length;
    if (available < 0) break;
    prefix.write(cluster);
  }
  return '$prefix$tail';
}

/// Label only the GM40 keyed archive with the manufacturer's document type.
/// Preserve generic binary sharing for SysEx and the community text formats.
XFile memoryExportFile(({Uint8List data, String name}) document) =>
    XFile.fromData(
      // A backup exposes a read-only view. The web file picker builds a
      // Blob from a JS Uint8Array, which cannot wrap Dart's immutable view.
      kIsWeb ? Uint8List.fromList(document.data) : document.data,
      name: document.name,
      mimeType: document.name.endsWith('.gm40memory')
          ? 'application/gm40remote'
          : document.name.endsWith('.zip')
          ? 'application/zip'
          : 'application/octet-stream',
    );

typedef MemoryDocument = ({Uint8List data, String name});

/// Each selected memory exports its portable keyed library. A raw SysEx
/// backup and its route metadata require a separate, explicit export.
/// Numbering preserves order and distinguishes identical or sanitized names
/// on case-insensitive filesystems without altering titles in the archive.
List<MemoryDocument> encodeMemorySelection(List<Memory> memories) {
  if (memories.isEmpty) throw ArgumentError('Select a memory to export.');
  if (memories.length == 1) return [encodeMemoryDocument(memories.single)];
  final width = memories.length.toString().length.clamp(2, 8);
  return [
    for (final (index, memory) in memories.indexed)
      (
        data: memory.library.encode(),
        name: _suggestedName(
          '${(index + 1).toString().padLeft(width, '0')} - ${memory.library.name}',
          'gm40memory',
        ),
      ),
  ];
}

/// A single save operation avoids browser multi-download restrictions.
/// All members are generated locally and use the same filename rules as
/// individual exports. The editor never extracts an incoming ZIP.
MemoryDocument encodeMemoryBundle(List<Memory> memories) {
  final documents = encodeMemorySelection(memories);
  if (documents.length == 1) return documents.single;
  final archive = Archive();
  for (final file in documents) {
    archive.add(ArchiveFile.bytes(file.name, file.data));
  }
  return (
    data: ZipEncoder().encodeBytes(archive),
    name: 'OpenMeister40 - ${documents.length} memories.zip',
  );
}

bool get _useShareSheet =>
    !kIsWeb &&
    {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }.contains(defaultTargetPlatform);

Future<bool> _share(
  BuildContext context,
  List<MemoryDocument> documents,
) async {
  final box = context.findRenderObject() as RenderBox;
  final result = await SharePlus.instance.share(
    ShareParams(
      files: documents.map(memoryExportFile).toList(),
      fileNameOverrides: [for (final document in documents) document.name],
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    ),
  );
  return result.status == ShareResultStatus.success;
}

Future<bool> _save(MemoryDocument document) async {
  final location = await getSaveLocation(suggestedName: document.name);
  if (location == null) return false;
  await memoryExportFile(document).saveTo(location.path);
  return true;
}

/// Share separate documents on phones and tablets. Desktops and browsers
/// receive one save dialog. A cancelled export leaves selection intact.
Future<bool> exportMemories(BuildContext context, List<Memory> memories) async {
  if (_useShareSheet) return _share(context, encodeMemorySelection(memories));
  final document = memories.length == 1
      ? encodeMemoryDocument(memories.single)
      : await compute(encodeMemoryBundle, memories);
  return _save(document);
}

Future<void> exportMemory(
  BuildContext context,
  Memory memory, {
  bool raw = false,
  bool textBank = false,
  int? singleSlot,
}) async {
  final document = encodeMemoryDocument(
    memory,
    raw: raw,
    textBank: textBank,
    singleSlot: singleSlot,
  );
  if (_useShareSheet) {
    await _share(context, [document]);
  } else {
    await _save(document);
  }
}
