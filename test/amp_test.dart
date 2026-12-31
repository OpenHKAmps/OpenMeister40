import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/amp/midi.dart';
import 'package:openmeister40/amp/parameters.dart';

void main() {
  group('Manual 1.3 section 8.3', () {
    test('complete chart with unique IDs and valid initial values', () {
      expect(byCc.keys, [
        1,
        4,
        7,
        9,
        12,
        20,
        21,
        22,
        23,
        24,
        25,
        26,
        27,
        28,
        29,
        30,
        31,
        52,
        53,
        54,
        55,
        56,
        57,
        63,
        64,
      ]);
      expect(parameters.length, byCc.length);
      expect(parameters.map((p) => p.id).toSet(), hasLength(25));
      for (final p in parameters) {
        expect(p.display(defaultValues[p.cc]!), isNotEmpty);
        for (var v = 0; v < 128; v++) {
          final index = p.indexFor(v);
          expect(p.indexFor(p.rawFor(index)), index);
        }
      }
      expect(() => defaultValues[30] = 127, throwsUnsupportedError);
    });

    test('selector sector boundaries from H&K chart', () {
      for (var raw = 0; raw < 128; raw++) {
        expect(byCc[31]!.indexFor(raw), raw ~/ 32);
        expect(byCc[12]!.indexFor(raw), raw ~/ 32);
        expect(
          byCc[30]!.indexFor(raw),
          [25, 51, 77, 101, 127].indexWhere((max) => raw <= max),
        );
        for (final p in parameters.where((p) => p.isSwitch)) {
          expect(p.display(raw), raw < 64 ? 'Off' : 'On');
        }
      }
      expect(() => byCc[12]!.rawFor(4), throwsRangeError);
      expect(() => byCc[31]!.indexFor(-1), throwsRangeError);
      expect(() => byCc[4]!.display(128), throwsRangeError);
    });

    test('native Delay Time quantizes once across all 256 positions', () {
      expect(delayCodeForMs(0), 0);
      expect(delayCodeForMs(2000), 255);
      expect(delayCodeForMs(60000 / 100), 107);
      expect(delayCodeForMs(60000 / 510), 13);
      // Rounding to whole milliseconds first would select another code.
      expect(delayCodeForMs(500.4), 88);
      expect(delayCodeForMs(500), 87);
      expect(() => delayCodeForMs(double.nan), throwsArgumentError);
      expect(() => delayMsForCode(-1), throwsRangeError);
      expect(() => delayMsForCode(256), throwsRangeError);
      for (var code = 0; code < 256; code++) {
        final ms = delayMsForCode(code);
        expect(delayCodeForMs(ms), code);
        expect(delayCodeForMs(ms.round()), code);
      }
      // Integer arithmetic gives an independent nearest-step check for
      // every tempo accepted by the faceplate, including both limits.
      for (var bpm = 44; bpm <= 1176; bpm++) {
        final numerator = (60000 - 51 * bpm) * 255;
        final denominator = 1309 * bpm;
        final nearest = (numerator + denominator ~/ 2) ~/ denominator;
        expect(delayCodeForMs(60000 / bpm), nearest.clamp(0, 255));
      }
      for (final (code, bpm) in [
        (13, 510),
        (106, 101),
        (107, 100),
        (108, 99),
        (255, 44),
      ]) {
        expect((60000 / delayMsForCode(code)).round(), bpm);
      }
    });

    test('delay round trips all steps, with finite endpoints', () {
      expect(delayRawForMs(-1), 0);
      expect(delayMsForRaw(0), 51);
      expect(delayMsForRaw(127), 1360);
      expect(delayRawForMs(500), 44);
      expect(delayRawForMs(1400), 127);
      for (var raw = 0; raw < 128; raw++) {
        expect(delayRawForMs(delayMsForRaw(raw)), raw);
        expect(delayFromControllers(raw, 0), raw * 2);
        expect(delayFromControllers(raw, 64), raw * 2 + 1);
      }
    });
  });

  group('MIDI channel messages', () {
    test('reports all channel and preset boundaries', () {
      for (var channel = 1; channel <= 16; channel++) {
        for (var value = 0; value <= 127; value++) {
          final bytes = [0xbf - 16 + channel, 56, value];
          final cc = AmpMessage.decode(bytes) as ControlChange;
          expect(cc.channel, channel);
          expect(cc.cc, 56);
          expect(cc.value, value);
          expect(cc.encode(), bytes);
          final pcBytes = [0xcf - 16 + channel, value];
          final pc = AmpMessage.decode(pcBytes) as ProgramChange;
          expect(pc.channel, channel);
          expect(pc.program, value);
          expect(pc.encode(), pcBytes);
        }
      }
      expect(ProgramChange(1, 0).bank, 1);
      expect(ProgramChange(1, 0).button, 'A');
      expect(ProgramChange(16, 127).bank, 32);
      expect(ProgramChange(16, 127).button, 'D');
    });

    test('reject invalid frames and local inputs without wrapping', () {
      for (final frame in <List<int>>[
        [],
        [0xb0],
        [0xb0, 1],
        [0xb0, 128, 2],
        [0xb0, 1, -1],
        [0xc0, 1, 2],
        [0xcf, 128],
        [0x90, 60, 100],
        [0x1c0, 0],
        [0xff, 0],
      ]) {
        expect(AmpMessage.decode(frame), isNull);
      }
      expect(() => ControlChange(0, 0, 0), throwsRangeError);
      expect(() => ControlChange(1, 128, 0), throwsRangeError);
      expect(() => ControlChange(1, 0, -1), throwsRangeError);
      expect(() => ProgramChange(17, 0), throwsRangeError);
      expect(() => ProgramChange(16, 128), throwsRangeError);
    });
  });

  group('SysEx projection', () {
    test('GM40 controller updates preserve the other modulation bits', () {
      for (var previous = 0; previous <= 255; previous++) {
        for (var value = 0; value <= 127; value++) {
          final type = modulationFromControl(12, value, previous);
          final rate = modulationFromControl(26, value, previous);
          if (type != value * 2 + previous % 2 ||
              rate != (previous ~/ 64) * 64 + value ~/ 2) {
            fail('Unexpected modulation mapping for $previous with $value');
          }
        }
      }
      expect(() => modulationFromControl(1, 0, 0), throwsArgumentError);
      expect(() => modulationFromControl(12, 128, 0), throwsRangeError);
      expect(() => modulationFromControl(26, 0, 256), throwsRangeError);
    });

    test('CC26 pairs are equivalent for every rate in every type', () {
      for (var step = 0; step <= 63; step++) {
        final cc = modulationRateControl(step);
        expect(cc, 2 * step + (step < 32 ? 0 : 1));
        for (var type = 0; type < 4; type++) {
          final raw = {12: type * 64 + step};
          final stored = sysexToCc(raw);
          expect(stored[26], cc);
          final alias = {...stored, 26: cc ^ 1};
          final currentRaw = ccToSysex(alias);
          expect(currentRaw, raw);
          expect(
            changedControls(
              current: alias,
              currentRaw: currentRaw,
              stored: stored,
              storedRaw: raw,
            ),
            isEmpty,
          );
        }
      }
      expect(() => modulationRateControl(-1), throwsRangeError);
      expect(() => modulationRateControl(64), throwsRangeError);
    });

    test('every eight-bit value survives a no-op edit', () {
      for (var raw = 0; raw < 256; raw++) {
        final source = {1: raw, 4: raw, 12: raw, 56: raw, 57: raw};
        final cc = sysexToCc(source);
        expect(cc[12], (raw >> 6) * 32);
        expect(cc[26]! >> 1, raw & 63);
        expect(ccToSysex(cc, original: source), source);
        expect(ccToSysex({21: 127}, original: source), {...source, 21: 255});
      }
    });

    test('edits retain counterpart of a split control', () {
      expect(ccToSysex({26: 127}, original: {12: 70}), {12: 127});
      expect(ccToSysex({12: 96}, original: {12: 70}), {12: 198});
      expect(ccToSysex({12: 96, 26: 20}), {12: 202});
      expect(modulationControl(3, 20), 101);
      expect(() => ccToSysex({26: 127}), throwsArgumentError);
    });

    test('serialized GM40 preset excludes live switches and pedals', () {
      final snapshot = ccToSysex(defaultValues);
      expect(
        snapshot.keys,
        unorderedEquals([
          1,
          4,
          12,
          21,
          22,
          23,
          24,
          25,
          27,
          28,
          29,
          30,
          31,
          55,
          56,
          57,
          63,
          64,
        ]),
      );
      expect(sysexToCc({30: 95, 31: 127, 52: 127, 53: 0, 80: 127}), {
        30: 93,
        31: 126,
        52: 127,
        53: 0,
      });
      expect(() => sysexToCc({4: 256}), throwsFormatException);
      expect(() => sysexToCc({30: 128}), throwsFormatException);
      expect(() => sysexToCc({31: 255}), throwsFormatException);
      expect(() => ccToSysex({12: 128}), throwsRangeError);
    });
  });
}
