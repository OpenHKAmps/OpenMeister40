import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/library/codec.dart';

const _levelIds = [56, 57, 21, 22, 23, 24, 25, 29, 28, 27, 1];

Gm40Library _bank(int offset) => Gm40Library(
  name: 'Set 🎸 #$offset',
  activePresetNumber: 127,
  readOnly: true,
  presets: List.generate(128, (i) {
    final n = i + offset;
    return Gm40Preset.fromSysex(
      {
        ...ccToSysex(defaultValues),
        for (final id in _levelIds) id: n,
        4: n,
        12: n,
        30: n % 5 * 31,
        31: n % 4 * 42,
        55: n.isEven ? 127 : 0,
        63: n.isOdd ? 127 : 0,
        64: n % 3 == 0 ? 127 : 0,
      },
      name: i == 0 ? null : 'Résumé $n',
      author: '테스트 $n',
    );
  }),
);

void main() {
  test(
    'preserves all 256 codes, nulls, non-BMP names and UID indexes above 255',
    () {
      for (final start in [0, 128]) {
        final original = _bank(start);
        final decoded = Gm40Library.decode(original.encode());
        expect(decoded.name, original.name);
        expect(decoded.readOnly, isTrue);
        expect(decoded.activePresetNumber, 127);
        expect(decoded.presets, hasLength(128));
        for (final (index, preset) in decoded.presets.indexed) {
          final source = original.presets[index];
          expect(preset.name, source.name);
          expect(preset.author, source.author);
          for (final id in _levelIds) {
            expect(preset.toSysex()[id], start + index, reason: 'Level $id');
          }
          expect(preset.toSysex(), source.toSysex());
          expect(
            preset.copyWith(values: preset.values).toSysex(),
            source.toSysex(),
          );
        }
      }
    },
  );

  test(
    'editing a single control retains the other low bits and moved slot names',
    () {
      final original = _bank(0);
      final before = original.presets[3];
      final changed = before.copyWith(values: {21: 127}, name: 'Solo');
      final reordered = [...original.presets]
        ..removeAt(3)
        ..insert(120, changed);
      final copy = Gm40Library.decode(
        original.copyWith(presets: reordered).encode(),
      );
      expect(copy.presets[120].toSysex(), {...before.toSysex(), 21: 255});
      expect(copy.presets[120].name, 'Solo');
      expect(copy.presets[3].name, original.presets[4].name);
      expect(original.presets[3].name, isNot('Solo'));
    },
  );

  test('rejects malformed archives before exposing slots', () {
    final encoded = _bank(0).encode();
    final classAt = latin1.decode(encoded).indexOf('GM40Preset');
    expect(classAt, greaterThan(8));
    for (final invalid in [
      encoded.sublist(0, 12),
      encoded.sublist(0, encoded.length - 1),
      Uint8List.fromList(encoded)..[classAt] = 0x42,
      Uint8List.fromList(encoded)..[encoded.length - 16] = 1,
      Uint8List.fromList(encoded)..[0] = 0x78,
      Uint8List.fromList(encoded)..[encoded.length - 26] = 0,
    ]) {
      expect(() => Gm40Library.decode(invalid), throwsFormatException);
    }
    expect(() => Gm40Preset.fromSysex({}), throwsFormatException);
    expect(
      () => Gm40Preset.fromSysex({...ccToSysex(defaultValues), 30: 99}),
      throwsFormatException,
    );
    expect(() => _bank(0).copyWith(presets: []), throwsFormatException);
  });

  test('maximum permitted Unicode library survives export', () {
    final long = Gm40Library(
      name: '🎼' * 512,
      presets: List.generate(
        128,
        (i) => Gm40Preset(
          name: '$i${'還' * 1021}',
          author: '$i${'音' * 1021}',
          values: defaultValues,
        ),
      ),
    );
    expect(
      Gm40Library.decode(long.encode()).presets.last.author,
      long.presets.last.author,
    );
    expect(
      () => long.copyWith(name: '🎼' * 513).encode(),
      throwsFormatException,
    );
  });
}
