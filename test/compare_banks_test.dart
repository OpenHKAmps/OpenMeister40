import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/gm36.dart';
import 'package:openmeister40/protocol/sysex.dart';

import '../tool/compare_banks.dart';

void main() {
  final blank = GmPreset.fromBytes(List.filled(32, 0));
  final records = List.filled(128, blank);
  final changed = records.toList()
    ..first = GmPreset.fromBytes(blank.bytes.toList()..[1] = 3)
    ..last = GmPreset.fromBytes(blank.bytes.toList()..[26] = 4);
  for (final (model, encode) in [
    ('gm36', Gm36Sysex.reportBank),
    ('gm40', GmSysex.reportBank),
  ]) {
    test('$model reports both visible and opaque differences at the edges', () {
      final frame = encode(records);
      expect(compareBanks(model, frame, frame)['identical'], true);
      final report = compareBanks(model, frame, encode(changed));
      expect(report['identical'], false);
      expect(report['differences'], [
        {
          'slot': 1,
          'byteOffsets': [1],
          'changedControllers': [56],
        },
        {
          'slot': 128,
          'byteOffsets': [26],
          'changedControllers': <int>[],
        },
      ]);
    });
    test('$model rejects truncation, checksum failure and a foreign model', () {
      final frame = encode(records);
      for (final bad in [
        frame.sublist(1),
        encode(records)..[12] ^= 1,
        model == 'gm36'
            ? GmSysex.reportBank(records)
            : Gm36Sysex.reportBank(records),
      ]) {
        expect(() => compareBanks(model, frame, bad), throwsFormatException);
      }
    });
  }
}
