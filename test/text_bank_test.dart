import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/text_bank.dart';

/// Synthetic control values chosen to distinguish field order and units.
String block(int slot) =>
    '''[preset]
number=$slot
name=Écho = $slot
modIntensity=1
powerSoak=93
delayTime=3
channelType=84
noiseGate=127
channelBoost=0
bass=7
mid=8
treble=9
modType=255
resonance=11
presence=12
delayFeedback=13
volume=14
delayLevel=15
gain=16
reverb=17
fxLoop=127
author=Test
''';

Gm40Library decode(String source) =>
    TextBank.decode(utf8.encode(source), name: 'Test library');

void main() {
  final ordered = [for (var slot = 1; slot <= 128; slot++) block(slot)];

  test(
    'slot numbers, author, UTF-8 and all raw controls survive interchange',
    () {
      final crlf = ordered.reversed.join().replaceAll('\n', '\r\n');
      final library = decode('\ufeff; comment\r\n# another\r\n\r\n$crlf');
      expect(library.name, 'Test library');
      expect(library.presets.first.name, 'Écho = 1');
      expect(library.presets.last.name, 'Écho = 128');
      expect(library.presets.first.author, 'Test');
      expect(library.presets.first.toSysex(), {
        1: 1,
        30: 93,
        4: 3,
        31: 84,
        63: 127,
        64: 0,
        21: 7,
        22: 8,
        23: 9,
        12: 255,
        24: 11,
        25: 12,
        27: 13,
        57: 14,
        28: 15,
        56: 16,
        29: 17,
        55: 127,
      });
      final saved = Gm40Library.decode(library.encode());
      expect(TextBank.encode(saved), utf8.encode(ordered.join()));
    },
  );

  test('full continuous range is retained across text and model', () {
    for (var raw = 0; raw <= 255; raw++) {
      final preset = TextBank.decodePreset(
        utf8.encode(
          block(1)
              .replaceFirst('gain=16', 'gain=$raw')
              .replaceFirst('delayTime=3', 'delayTime=$raw')
              .replaceFirst('modType=255', 'modType=$raw'),
        ),
      );
      final decoded = TextBank.decodePreset(TextBank.encodePreset(preset));
      for (final id in [56, 4, 12]) {
        expect(decoded.toSysex()[id], raw);
      }
    }
  });

  test('single preset ignores source number and normalizes legacy spelling and selectors', () {
    final data = block(123)
        .replaceFirst('treble=', 'treeble=')
        .replaceFirst('powerSoak=93', 'powerSoak=95')
        .replaceFirst('channelType=84', 'channelType=127')
        .replaceFirst('channelBoost=0', 'channelBoost=1');
    final single = TextBank.decodePreset(utf8.encode(data));
    expect(single.toSysex()[23], 9);
    expect(single.toSysex()[30], 93);
    expect(single.toSysex()[31], 126);
    expect(single.toSysex()[64], 127);
    expect(
      utf8.decode(TextBank.encodePreset(single)),
      isNot(contains('number=')),
    );
    expect(
      () => TextBank.decodePreset(utf8.encode(ordered.join())),
      throwsFormatException,
    );
  });

  test(
    'reject partial banks and invalid or unknown controls before conversion',
    () {
      final bank = ordered.join();
      for (final text in [
        '',
        ordered.skip(1).join(),
        bank + block(1),
        bank.replaceFirst('number=2', 'number=1'),
        bank.replaceFirst('number=1', 'number=0'),
        bank.replaceFirst('number=1', 'number=129'),
        bank.replaceFirst('number=1', ''),
        bank.replaceFirst('gain=16', 'gain=256'),
        bank.replaceFirst('gain=16', 'gain=0x7f'),
        bank.replaceFirst('gain=16', 'gain=-1'),
        bank.replaceFirst('gain=16', 'gain=3.5'),
        bank.replaceFirst('gain=16', 'gain='),
        bank.replaceFirst('gain=16', 'gain=1\ngain=2'),
        bank.replaceFirst('gain=16', 'future=1\ngain=2'),
        bank.replaceFirst('powerSoak=93', ''),
        bank.replaceFirst('[preset]', '[unknown]'),
        bank.replaceFirst('treble=9', 'treeble=2\ntreble=9'),
        bank.replaceFirst('name=Écho = 1', 'name='),
        'outside=0\n$bank',
      ]) {
        expect(() => decode(text), throwsFormatException);
      }
      expect(() => TextBank.decodePreset([0xff]), throwsFormatException);
    },
  );

  test('output cannot inject sections or silently truncate names', () {
    for (final name in ['Title\n[preset]', 'a' * 65, 'Null\x00byte']) {
      final preset = Gm40Preset(name: name, values: {});
      expect(() => TextBank.encodePreset(preset), throwsFormatException);
    }
    final data = TextBank.encodePreset(Gm40Preset(values: {}));
    expect(TextBank.decodePreset(data).name, 'Untitled');
  });
}
