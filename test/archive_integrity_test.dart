import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/archive.dart';
import 'package:openmeister40/library/binary_plist.dart';
import 'package:openmeister40/library/codec.dart';

typedef Fields = Map<String, Object>;

const _levelFields = {
  'gain': 56,
  'volume': 57,
  'bass': 21,
  'mid': 22,
  'treble': 23,
  'resonance': 24,
  'presence': 25,
  'modIntensity': 1,
  'reverbLevel': 29,
  'delayLevel': 28,
  'delayFeedback': 27,
};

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
  test('only exact unlabelled archive defaults skip replacement review', () {
    final blank = Gm40Preset.empty();
    final rounded = Gm40Preset.fromSysex(blank.toSysex());
    expect(rounded.toSysex(), blank.toSysex());
    expect(rounded.isEmptyPreset, isFalse);
    final library = Gm40Library(
      name: 'Draft',
      presets: [
        blank,
        rounded,
        blank.copyWith(author: 'Credit'),
        blank.copyWith(name: 'Empty preset'),
        ...List.filled(124, rounded),
      ],
    );
    expect(library.emptySlots, {0});
    expect(Gm40Library.decode(library.encode()).emptySlots, {0});
  });

  final source = Gm40Library(
    name: 'Synthetic',
    presets: List.generate(
      128,
      (i) => Gm40Preset(name: i == 0 ? null : '', values: const {}),
    ),
  ).encode();

  group('Explicit GM36 memory conversion', () {
    final legacyBank = ArchiveBank(
      model: ArchiveModel.gm36,
      name: 'Échos 🎸',
      readOnly: true,
      activePresetNumber: 93,
      presets: [
        for (var i = 0; i < 128; i++)
          ArchivePreset.fromSysex(
            {
              ...Gm40Preset.empty().toSysex(),
              30: (i % 5) * 31,
              56: 255 - i,
              4: 2 * i + 1,
              12: i,
            },
            name: i == 0 ? null : 'Tone $i',
            author: i == 0 ? '' : 'Œ',
          ),
      ],
    );

    for (final legacy in [false, true]) {
      test('preserves every slot and metadata, legacy spelling $legacy', () {
        final input = _Fixture.fromBytes(legacyBank.encode());
        if (legacy) {
          input.root['readOnly'] = input.root.remove('readonly')!;
        }
        input.first['bass'] = const PlistReal(43.125, wide: true);
        final bytes = input.encode();
        expect(() => Gm40Library.decode(bytes), throwsFormatException);
        final copy = Gm40Library.fromGm36Memory(bytes);
        final output = copy.encode();
        expect(() => Gm40Library.fromGm36Memory(output), throwsFormatException);
        final reopened = Gm40Library.decode(output);
        expect(reopened.name, legacyBank.name);
        expect(reopened.readOnly, isTrue);
        expect(reopened.activePresetNumber, 93);
        for (final (i, preset) in reopened.presets.indexed) {
          final original = legacyBank.presets[i];
          expect(preset.name, original.name);
          expect(preset.author, original.author);
          expect(preset.toSysex(), {
            ...original.toSysex(),
            if (i == 0) 21: 110,
          });
        }
        final bass = _Fixture.fromBytes(output).first['bass'] as PlistReal;
        expect(bass.wide, isTrue);
        expect(bass.value, 43.125);
      });
    }

    test('rejects wrong model, ambiguous protection and mixed arrays', () {
      expect(() => Gm40Library.fromGm36Memory(source), throwsFormatException);
      final input = _Fixture.fromBytes(legacyBank.encode());
      input.root['readOnly'] = false;
      expect(
        () => Gm40Library.fromGm36Memory(input.encode()),
        throwsFormatException,
      );
      input.root.remove('readOnly');
      final objects = input.archive[r'$objects'] as List<Object>;
      input.first[r'$class'] = Uid(objects.length);
      objects.add({
        r'$classname': 'GM40Preset',
        r'$classes': ['GM40Preset', 'NSObject'],
      });
      expect(
        () => Gm40Library.fromGm36Memory(input.encode()),
        throwsFormatException,
      );
    });
  });

  test(
    'empty preset stores exact half levels, silent speaker and nil labels',
    () {
      final empty = ArchivePreset.empty();
      final output = ArchiveBank(
        model: ArchiveModel.gm40,
        name: 'Blanks',
        presets: List.filled(128, empty),
      ).encode();
      final row = _Fixture.fromBytes(output).first;
      expect((row['name'] as Uid).index, 0);
      expect((row['author'] as Uid).index, 0);
      expect(row['version'], 1);
      expect(row['presetBank'], 127);
      for (final key in ['speakerPower', 'modType', 'soundChannel']) {
        expect(row[key], 0);
      }
      expect(row['speakerOff'], isTrue);
      for (final key in ['boost', 'noiseGate', 'fxLoop']) {
        expect(row[key], isFalse);
      }
      const half = {56, 57, 21, 22, 23, 24, 25};
      for (final entry in {
        ..._levelFields,
        'modRate': 12,
        'delayTime': 4,
      }.entries) {
        final real = row[entry.key] as PlistReal;
        expect(real.wide, isFalse);
        expect(
          real.value,
          entry.key == 'delayTime'
              ? 51
              : half.contains(entry.value)
              ? 50
              : 0,
        );
      }
      final raw = Gm40Library.decode(output).presets.first.toSysex();
      expect(raw, {
        for (final id in _levelFields.values) id: half.contains(id) ? 127 : 0,
        for (final id in [12, 4, 55, 63, 64, 30, 31]) id: 0,
      });
    },
  );

  test('all eleven level getters follow GM40Remote across 0–100 percent', () {
    final fixture = _Fixture.fromBytes(source);
    for (var n = 0; n <= 100; n++) {
      final row = fixture.resolve(fixture.slots[n]);
      for (final key in _levelFields.keys) {
        row[key] = PlistReal(n.toDouble());
      }
    }
    final bank = Gm40Library.decode(fixture.encode());
    for (var n = 0; n <= 100; n++) {
      // Independent integer rounding except for the two binary64 boundary
      // results from the 1.1.1 ARM64 level getters.
      final expected = switch (n) {
        50 => 127,
        90 => 229,
        _ => (n * 255 + 50) ~/ 100,
      };
      final raw = bank.presets[n].toSysex();
      for (final entry in _levelFields.entries) {
        expect(raw[entry.value], expected, reason: '${entry.key} at $n%');
      }
    }
  });

  test('fractional levels project through binary32 without rewriting source precision', () {
    final fixture = _Fixture.fromBytes(source);
    fixture.first.addAll({
      'gain': const PlistReal(50.00000001, wide: true),
      'volume': const PlistReal(50.000004),
      'bass': const PlistReal(89.99999),
      'mid': const PlistReal(90.00001),
      'treble': const PlistReal(12.5),
      'presence': 90,
      'modType': 0,
      'modRate': const PlistReal(50),
    });
    final bank = Gm40Library.decode(fixture.encode());
    final preset = bank.presets.first;
    final raw = preset.toSysex();
    expect(
      [
        for (final id in [56, 57, 21, 22, 23, 25, 12]) raw[id],
      ],
      [127, 128, 229, 230, 32, 229, 32],
    );
    final edited = preset.withRaw({...raw, 23: 120});
    final row = _Fixture.fromBytes(
      bank.copyWith(presets: [edited, ...bank.presets.skip(1)]).encode(),
    ).first;
    final gain = row['gain'] as PlistReal;
    expect(gain.wide, isTrue);
    expect(gain.value, 50.00000001);
    expect(row['presence'], 90);
    expect((row['treble'] as PlistReal).value, isNot(12.5));
  });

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
