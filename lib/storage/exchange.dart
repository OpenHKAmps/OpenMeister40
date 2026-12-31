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

Future<Memory?> importMemory() async {
  final file = await openFile();
  if (file == null) return null;
  if (await file.length() > 4 * 1024 * 1024) {
    throw const FormatException('Memory exceeds 4 MiB');
  }
  return decodeMemoryDocument(await file.readAsBytes(), file.name);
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
  final stem = memory.library.name.replaceAll(
    RegExp(r'[\x00-\x1f<>:"/\\|?*]'),
    '_',
  );
  final name = '$stem.$extension';
  return (data: data, name: name);
}

Future<void> exportMemory(
  BuildContext context,
  Memory memory, {
  bool raw = false,
  bool textBank = false,
  int? singleSlot,
}) async {
  final (:data, :name) = encodeMemoryDocument(
    memory,
    raw: raw,
    textBank: textBank,
    singleSlot: singleSlot,
  );
  final file = XFile.fromData(
    data,
    name: name,
    mimeType: 'application/octet-stream',
  );
  if (!kIsWeb &&
      {
        TargetPlatform.android,
        TargetPlatform.iOS,
      }.contains(defaultTargetPlatform)) {
    final box = context.findRenderObject() as RenderBox;
    await SharePlus.instance.share(
      ShareParams(
        files: [file],
        fileNameOverrides: [name],
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    return;
  }
  final location = await getSaveLocation(suggestedName: name);
  if (location != null) await file.saveTo(location.path);
}
