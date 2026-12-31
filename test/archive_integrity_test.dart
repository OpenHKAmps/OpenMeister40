import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/binary_plist.dart';
import 'package:openmeister40/library/codec.dart';

typedef Fields = Map<String, Object>;

/// Edit the serialized object graph independently of the public preset API.
/// Resolve UIDs from their actual references, never from fixed table indexes.
class _Fixture {
  _Fixture(this.archive);

  factory _Fixture.fromBytes(List<int> bytes) =>
      _Fixture(BinaryPlistReader.decode(bytes) as Fields);

  final Fields archive;
  Fields resolve(Object? uid) =>
      (archive[r'$objects'] as List<Object>)[(uid as Uid).index] as Fields;
  Fields get root => resolve((archive[r'$top'] as Fields)['root']);
  Fields get array => resolve(root['presets']);
  List<Object> get slots => array['NS.objects'] as List<Object>;
  Fields get first => resolve(slots.first);
  Fields get arrayClass => resolve(array[r'$class']);

  Uint8List encode() => BinaryPlistWriter.encode(archive);
}

void main() {
  final source = Gm40Library(
    name: 'Synthetic',
    presets: List.generate(
      128,
      (i) => Gm40Preset(name: i == 0 ? null : '', values: const {}),
    ),
  ).encode();

  test(
    'metadata edits preserve wide real fields and a dormant speaker power',
    () {
      final fixture = _Fixture.fromBytes(source);
      const delay = 210.123456789;
      const speed = 42.000000001;
      fixture.first.addAll({
        'delayTime': const PlistReal(delay, wide: true),
        'modRate': const PlistReal(speed, wide: true),
        'speakerOff': true,
        'speakerPower': 3,
        'volume': 47,
      });
      final bank = Gm40Library.decode(fixture.encode());
      expect(bank.presets.first.name, isNull);
      expect(bank.presets[1].name, isEmpty);
      expect(bank.presets.first.delayMs, 210);
      final edited = bank.presets.first.copyWith(
        author: 'Å 🎼',
        values: {56: 127, 12: 64},
      );
      final result = bank.copyWith(presets: [edited, ...bank.presets.skip(1)]);
      final row = _Fixture.fromBytes(result.encode()).first;
      expect((row['delayTime'] as PlistReal).wide, isTrue);
      expect((row['delayTime'] as PlistReal).value, delay);
      expect((row['modRate'] as PlistReal).value, speed);
      expect(row['speakerPower'], 3);
      expect(row['volume'], 47);
      expect(row['speakerOff'], isTrue);
      expect(row['modType'], 2);
      expect((row['gain'] as PlistReal).wide, isFalse);
      expect(Gm40Library.decode(result.encode()).presets.first.author, 'Å 🎼');
    },
  );

  test(
    'accepts a complete NSArray and emits the manufacturer mutable shape',
    () {
      final input = _Fixture.fromBytes(source);
      input.arrayClass.addAll({
        r'$classname': 'NSArray',
        r'$classes': ['NSArray', 'NSObject'],
      });
      final output = Gm40Library.decode(input.encode()).encode();
      expect(
        _Fixture.fromBytes(output).arrayClass[r'$classname'],
        'NSMutableArray',
      );
    },
  );

  test(
    'rejects inconsistent or unsafe keyed graphs before exposing a bank',
    () {
      final changes = <String, void Function(_Fixture)>{
        'wrong class chain': (a) =>
            a.arrayClass[r'$classes'] = ['NSArray', 'NSObject'],
        'unknown class': (a) => a.first[r'$class'] = a.root[r'$class']!,
        'invalid name UID': (a) => a.first['name'] = const Uid(9999),
        'record in place of author': (a) => a.first['author'] = a.slots[1],
        'duplicate slot': (a) => a.slots[1] = a.slots.first,
        'partial bank': (a) =>
            a.array['NS.objects'] = a.slots.take(127).toList(),
        'future format': (a) => a.root['version'] = 2,
        'extension field': (a) => a.first['unrecognized'] = const Uid(2),
        'bad index': (a) => a.root['activePresetNumber'] = 128,
        'non-boolean toggle': (a) => a.first['boost'] = 1,
        'non-integer channel': (a) =>
            a.first['soundChannel'] = const PlistReal(1),
        'channel overflow': (a) => a.first['soundChannel'] = 4,
        'NaN delay': (a) => a.first['delayTime'] = const PlistReal(double.nan),
        'infinite gain': (a) =>
            a.first['gain'] = const PlistReal(double.infinity),
        'impossible delay': (a) => a.first['delayTime'] = const PlistReal(1),
      };
      for (final entry in changes.entries) {
        final fixture = _Fixture.fromBytes(source);
        entry.value(fixture);
        expect(
          () => Gm40Library.decode(fixture.encode()),
          throwsFormatException,
          reason: entry.key,
        );
      }
    },
  );

  test(
    'rejects non-byte integers and isolated surrogates on input and output',
    () {
      final oversized = source.toList()..[0] += 256;
      expect(() => Gm40Library.decode(oversized), throwsFormatException);
      final input = BinaryPlistWriter.encode({'key': '\u0401'});
      // The only UTF-16 string consists of one big-endian code unit.
      final index = input.indexOf(0x61);
      expect(index, greaterThan(7));
      input[index + 1] = 0xd8;
      expect(() => BinaryPlistReader.decode(input), throwsFormatException);
      final bank = Gm40Library.decode(source);
      expect(
        () => bank.copyWith(name: 'bad\udfff').encode(),
        throwsFormatException,
      );
    },
  );
}
