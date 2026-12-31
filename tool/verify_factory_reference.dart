/// Offline check against two local GM40Remote 1.1.1 (25022702) data tables.
/// Only aggregate results leave the process. Nothing is extracted or sent.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/library/catalogue.dart';
import 'package:openmeister40/library/text_bank.dart';
import 'package:openmeister40/protocol/sysex.dart';

const _nameHash =
    '3f6edb7985ec3937a449b4c659c8140531a7e5d4d2b21e8b205da41a6f1f3c9a';
const _toneHash =
    '1946bcd70df2c519dbc640130976260aa8bd317cbaebf49955668206d2ea0a5d';

Uint8List _pinned(File file, String expected) {
  if (file.lengthSync() > 4 * 1024 * 1024) {
    throw const FormatException('Unexpected input size.');
  }
  final bytes = file.readAsBytesSync();
  if (sha256.convert(bytes).toString() != expected) {
    throw const FormatException(
      'Different file or version. Check the source and build.',
    );
  }
  return bytes;
}

/// The table has 13 unsigned levels, two zero bytes and combined flags.
/// It is not wire SysEx. Compare through the actual importer and packer.
/// This layout is tested only for the values present in this reference.
List<int> referenceBytes(GmPreset preset) {
  final bytes = preset.bytes;
  return [
    for (var i = 0; i < 26; i += 2) (bytes[i] << 7) | bytes[i + 1],
    // Both columns are zero in all 90 records. Their meaning is unknown.
    0, 0,
    ((bytes[30] & 1) << 7) | bytes[31],
  ];
}

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'Pass the inner GM40Remote.app folder and the pinned community .gm40 file.',
    );
    exitCode = 64;
    return;
  }
  final bundle = Directory(args.first);
  String table(String kind, String digest) => utf8.decode(
    _pinned(
      File.fromUri(bundle.uri.resolve('factory_preset_${kind}_table.dat')),
      digest,
    ),
  );
  final names = RegExp(r'\{\s*@"([^"]*)",\s*@"[^"]*"\s*\}')
      .allMatches(table('name', _nameHash))
      .toList();
  final tones = const LineSplitter().convert(table('midiamp', _toneHash));
  final bank = TextBank.decode(
    _pinned(File(args.last), communityFactoryHash),
    name: 'Local comparison',
  );
  if (names.length != 90 || tones.length != 90 || bank.presets.length != 128) {
    throw const FormatException('Unexpected reference or bank length.');
  }
  final hex = RegExp(r'0x([0-9a-fA-F]{2})');
  for (final (index, line) in tones.indexed) {
    final source = bank.presets[index];
    final actual = referenceBytes(GmPreset.fromValues(source.toSysex()));
    final expected = hex
        .allMatches(line)
        .map((match) => int.parse(match[1]!, radix: 16))
        .toList();
    if (names[index].group(1) != source.name ||
        expected.length != actual.length ||
        actual.indexed.any((p) => expected[p.$1] != p.$2)) {
      throw FormatException('Reference mismatch at slot ${index + 1}');
    }
  }
  stdout.writeln(
    'Slots 1–90 match by name and all 16 reference bytes. '
    'No comparison for authors, slots 91–128 or hardware.',
  );
}
