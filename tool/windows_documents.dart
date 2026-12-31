/// Local, synthetic startup files for tool/windows_smoke.ps1. No transport
/// imports, catalog writes or hardware. Verification reads a fresh profile.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/library/codec.dart';

const _deluxe = '04 Studio 雪 40.SyX';
const _beta = '03 Studio 雪 36.SyX';

const _warm = '05 Warm 雪.syx';

/// Two independent, synthetic SysEx banks. Build from the fixed frame layout
/// so rejection of the foreign model requires no decoder for that product.
Uint8List _bank(int member, {bool warm = false}) {
  final bytes = Uint8List(4108)
    ..setRange(0, 10, [240, 0, 32, 68, 0, 16, 0, member, 0, 65])
    ..last = 247;
  for (var i = 0; i < 128; i++) {
    bytes[10 + i * 32 + 1] = i;
    bytes[10 + i * 32 + 26] = 127 - i;
  }
  if (warm) bytes[11] = 42;
  bytes[4106] = bytes.take(4106).fold<int>(0, (a, b) => a ^ b) & 127;
  return bytes;
}

/// Include bad input and a foreign model before the valid bank.
Map<String, Uint8List> documentInputs() {
  return {
    '01 Damaged.syx': Uint8List.fromList([0xf0, 0x01, 0xf7]),
    '02 Oversized.syx': Uint8List(4 * 1024 * 1024 + 1)..[0] = 0xf0,
    _beta: _bank(6),
    _deluxe: _bank(10),
    _warm: _bank(10, warm: true),
  };
}

void createInputs(Directory destination) {
  if (FileSystemEntity.typeSync(destination.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw StateError('Use a fresh document directory.');
  }
  destination.createSync();
  for (final entry in documentInputs().entries) {
    File('${destination.path}/${entry.key}')
      ..createSync(exclusive: true)
      ..writeAsBytesSync(entry.value);
  }
}

Map<String, dynamic> _readRecord(File file) {
  final text = file.readAsStringSync();
  final newline = text.indexOf('\n');
  final payload = text.substring(newline + 1);
  if (newline != 64 ||
      sha256.convert(utf8.encode(payload)).toString() !=
          text.substring(0, newline)) {
    throw const FormatException('Invalid catalog checksum');
  }
  final record = jsonDecode(payload) as Map<String, dynamic>;
  if (record['version'] != 1) {
    throw const FormatException('Unexpected catalog version');
  }
  return record;
}

void verifyInputs(Directory inputs) {
  final expected = documentInputs();
  for (final entry in expected.entries) {
    final file = File('${inputs.path}/${entry.key}');
    if (file.lengthSync() != entry.value.length ||
        sha256.convert(file.readAsBytesSync()) != sha256.convert(entry.value)) {
      throw StateError('A source file changed.');
    }
  }
}

/// A successful handoff leaves the draft active with two protected imports.
void verifyDocuments(Directory inputs, Directory support) {
  verifyInputs(inputs);
  final catalog = Directory('${support.path}/memories');
  const suffix = '.gh';
  final active = File('${catalog.path}/active').readAsStringSync();
  final files = catalog
      .listSync(followLinks: false)
      .whereType<File>()
      .where((file) => file.path.endsWith(suffix))
      .toList();
  if (files.length != 3) {
    throw StateError('Expected one draft plus startup and forwarded backups.');
  }
  final expected = documentInputs();
  final remaining = <String>{_deluxe, _warm};
  var foundDraft = false;
  for (final file in files) {
    final backup = _readRecord(file);
    if (file.uri.pathSegments.last == active) {
      if (backup.containsKey('sysex')) throw StateError('Draft replaced.');
      foundDraft = true;
      continue;
    }
    final name = remaining
        .where((key) => backup['sysex'] == base64Encode(expected[key]!))
        .firstOrNull;
    if (name == null || backup['backup'] != true) {
      throw StateError('Unexpected or unprotected backup.');
    }
    remaining.remove(name);
    final library = Gm40Library.decode(
      base64Decode(backup['library'] as String),
    );
    if (library.name != name.substring(0, name.length - 4)) {
      throw StateError('Unexpected backup title or protection.');
    }
  }
  if (!foundDraft || remaining.isNotEmpty) {
    throw StateError('Missing draft or backup.');
  }
}

void main(List<String> args) {
  switch (args) {
    case ['create', final folder]:
      createInputs(Directory(folder));
    case ['verify', final folder, final support]:
      verifyDocuments(Directory(folder), Directory(support));
    default:
      throw ArgumentError('Expected create DIR or verify DIR SUPPORT.');
  }
}
