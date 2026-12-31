import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'catalog.dart';
import 'legacy_import_stub.dart'
    if (dart.library.io) 'legacy_import_native.dart'
    as platform;

const supportsLegacyImport = platform.supportsLegacyImport;

/// A bounded, ordered view of only the folder the user selected.
final class LegacyFolder {
  LegacyFolder(
    this.keys,
    this.journalPresent,
    this.orderIgnored,
    this.foreign,
    this.read,
  );
  final Set<String> keys;
  final bool journalPresent;
  final bool orderIgnored;
  final int foreign;
  final Future<String> Function(String key) read;
}

final class LegacyImportResult {
  LegacyImportResult._(LegacyFolder source)
    : journalPresent = source.journalPresent,
      orderIgnored = source.orderIgnored,
      skipped = source.foreign;
  int imported = 0;
  int duplicates = 0;
  int deleted = 0;
  int skipped;
  final bool journalPresent;
  final bool orderIgnored;

  String get summary => [
    'Imported $imported · Already present $duplicates · Deleted $deleted · Skipped $skipped.',
    if (skipped != 0)
      'Check permissions, file sizes, model and original records.',
    if (orderIgnored) 'Order unreadable. Used filename order.',
    'Active selection unchanged.',
    if (journalPresent) 'Transfer files detected and ignored.',
    'Transfer journals are not checked or migrated. Resolve unfinished transfers in the old app.',
  ].join(' ');
}

Memory _parse(String text) {
  final memory = Memory.parse(text);
  // Memory.parse accepts future envelope fields. Migration accepts only
  // exact, lossless output of the legacy version-one writer.
  if (memory.serialize() != text) {
    throw const FormatException('Unexpected Deluxe 40 record.');
  }
  return memory;
}

/// Append validated records without changing the current selection. Hash
/// complete canonical content including titles, protection and raw bank bytes.
/// File names, active selection and legacy ordering are never identifiers.
Future<LegacyImportResult> importLegacyFolder(
  Catalog catalog,
  String path,
) async {
  final source = await platform.openLegacyFolder(path, '.gh');
  final result = LegacyImportResult._(source);
  String digest(Memory item) =>
      sha256.convert(utf8.encode(item.serialize())).toString();
  final known = <String>{for (final item in catalog.items) digest(item)};
  for (final key in source.keys) {
    final Memory item;
    final String hash;
    try {
      final text = await source.read(key);
      if (text == 'deleted') {
        result.deleted++;
        continue;
      }
      item = _parse(text);
      hash = digest(item);
    } catch (_) {
      // Damaged input is isolated to one record. Destination failures below
      // must stop the import, never masquerade as bad source files.
      result.skipped++;
      continue;
    }
    if (!known.add(hash)) {
      result.duplicates++;
      continue;
    }
    try {
      await catalog.add(item, activate: false);
      result.imported++;
    } catch (_) {
      throw StateError(
        'Import stopped after ${result.imported} additions. '
        'Check available storage, reopen the app and retry. '
        'The original folder was left unchanged.',
      );
    }
  }
  return result;
}
