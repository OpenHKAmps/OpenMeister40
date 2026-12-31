import 'dart:convert';
import 'dart:io';

import 'legacy_import.dart' show LegacyFolder;

const supportsLegacyImport = true;

// A 3 MiB binary archive expands to 4 MiB before the optional MIDI bank,
// digest and JSON envelope. Never accept unlimited files or folder sizes.
const _recordLimit = 5 * 1024 * 1024;
const _catalogLimit = 64 * 1024 * 1024;

Future<List<int>> _read(FileSystemEntity entry, int limit) async {
  if (entry is! File ||
      await FileSystemEntity.type(entry.path, followLinks: false) !=
          FileSystemEntityType.file) {
    throw const FormatException('Expected a regular file.');
  }
  final before = await entry.stat();
  if (before.type != FileSystemEntityType.file ||
      before.size < 1 ||
      before.size > limit ||
      (!Platform.isWindows && before.mode & 0xf000 != 0x8000)) {
    throw const FormatException('Invalid memory file size or type.');
  }
  // Bound the actual read too, in case the source changes after the stat.
  final handle = await entry.open();
  final List<int> bytes;
  try {
    bytes = await handle.read(before.size + 1);
  } finally {
    await handle.close();
  }
  final after = await entry.stat();
  if (bytes.length != before.size ||
      after.size != before.size ||
      after.changed != before.changed ||
      after.modified != before.modified ||
      await FileSystemEntity.type(entry.path, followLinks: false) !=
          FileSystemEntityType.file) {
    throw const FormatException('Source changed during import.');
  }
  return bytes;
}

/// Read only direct children returned by the picker. The order file never
/// supplies a path, and opening a LocalStore here would create directories.
Future<LegacyFolder> openLegacyFolder(String path, String extension) async {
  // A trailing separator can make a POSIX type check follow the final link.
  final dir = Directory(path.replaceFirst(RegExp(r'/+$'), ''));
  if (dir.path.trim().isEmpty ||
      await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
    throw const FormatException(
      'Select the original catalog folder, not a link.',
    );
  }
  final entries = <String, FileSystemEntity>{};
  FileSystemEntity? order;
  var journal = false;
  var foreign = 0;
  await for (final entry in dir.list(followLinks: false)) {
    final name = entry.uri.pathSegments.where((part) => part.isNotEmpty).last;
    if (name.startsWith('.')) continue;
    if (name == 'order') order = entry;
    if (name.endsWith('.plan') ||
        name.endsWith('.state') ||
        name == 'transfers') {
      journal = true;
    }
    if (name.endsWith(extension)) {
      entries[name] = entry;
      if (entries.length > 4096) {
        throw const FormatException('Select at most 4096 catalog records.');
      }
    } else if (name.endsWith('.gh') || name.endsWith('.g36')) {
      foreign++;
    }
  }
  if (entries.isEmpty) {
    throw FormatException(
      'Choose the catalog folder containing $extension files. '
      'Other models and transfer journals cannot be imported.',
    );
  }
  final keys = <String>{};
  var orderIgnored = false;
  if (order != null) {
    try {
      final saved =
          jsonDecode(utf8.decode(await _read(order, 512 * 1024))) as List;
      final ordered = List<String>.from(saved);
      keys.addAll(ordered.where(entries.containsKey));
    } catch (_) {
      orderIgnored = true;
    }
  }
  keys.addAll(entries.keys.toList()..sort());
  var remaining = _catalogLimit;
  return LegacyFolder(keys, journal, orderIgnored, foreign, (key) async {
    final bytes = await _read(entries[key]!, remaining.clamp(0, _recordLimit));
    remaining -= bytes.length;
    return utf8.decode(bytes);
  });
}
