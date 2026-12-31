// Compare two original bank replies without opening a port or writing files.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/protocol/gm36.dart';
import 'package:openmeister40/protocol/sysex.dart';

List<GmPreset> _decode(String model, List<int> data) {
  if (data.length != 4108) {
    throw const FormatException('Expected a single complete bank frame.');
  }
  if (model == 'gm36') {
    final frame = Gm36Sysex.decode(data);
    if (frame.fromAmp && frame.command == 0x41) return frame.bank;
  } else if (model == 'gm40') {
    final frame = GmSysex.decode(data);
    if (frame.fromAmp && frame.command == 0x41) return frame.bank;
  }
  throw const FormatException('Expected an amplifier bank reply.');
}

/// Report offsets even when all interpreted controls agree. Avoid including
/// device identifiers, filenames or parameter values in the result.
Map<String, Object> compareBanks(
  String model,
  List<int> first,
  List<int> second,
) {
  final left = _decode(model, first);
  final right = _decode(model, second);
  final differences = <Map<String, Object>>[];
  for (var slot = 0; slot < left.length; slot++) {
    final a = left[slot];
    final b = right[slot];
    final offsets = [
      for (var i = 0; i < a.bytes.length; i++)
        if (a.bytes[i] != b.bytes[i]) i,
    ];
    if (offsets.isEmpty) continue;
    differences.add({
      'slot': slot + 1,
      'byteOffsets': offsets,
      'changedControllers': [
        for (final id in a.values.keys)
          if (a.values[id] != b.values[id]) id,
      ],
    });
  }
  return {
    'model': model,
    'sha256': [
      sha256.convert(first).toString(),
      sha256.convert(second).toString(),
    ],
    'identical': differences.isEmpty,
    'differences': differences,
  };
}

Future<void> main(List<String> args) async {
  if (args.length != 3 || !{'gm36', 'gm40'}.contains(args.first)) {
    stderr.writeln(
      'Usage: dart tool/compare_banks.dart gm36|gm40 FIRST.syx SECOND.syx',
    );
    exitCode = 64;
    return;
  }
  try {
    final frames = <List<int>>[];
    for (final path in args.skip(1)) {
      final file = File(path);
      if (await file.length() != 4108) {
        throw const FormatException('Expected 4108 bytes in each file.');
      }
      frames.add(await file.readAsBytes());
    }
    final result = compareBanks(args.first, frames.first, frames.last);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result));
    if (result['identical'] != true) exitCode = 2;
  } on FormatException catch (error) {
    stderr.writeln('Invalid bank: ${error.message}');
    exitCode = 1;
  } on FileSystemException {
    stderr.writeln('Cannot read a bank file.');
    exitCode = 1;
  }
}
