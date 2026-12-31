import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';

List<int> hex(String source) => source
    .trim()
    .split(RegExp(r'\s+'))
    .map((s) => int.parse(s, radix: 16))
    .toList();

// Published capture data only, framed here with F0/F7. See docs/protocol.md
// for firmware, author, revision and source. Never replay fixtures on hardware.
final stored = hex('''
F0 00 20 44 00 10 00 0A 00 40 00 00 7C 00 1E 00 14 00 28 00 32 00 3C 00 50 00 7F
01 34 00 00 01 5D 01 0C 00 00 00 0A 00 00 00 00 01 40 1E F7
''');
final switched = hex('''
F0 00 20 44 00 10 00 0A 00 40 7F 7F 01 00 03 00 6A 01 06 01 3A 00 74 00 1A 01 01
01 34 01 20 01 5D 01 0C 01 49 00 0A 00 00 00 00 01 41 33 F7
''');

void main() {
  test('published firmware 1.16 reports and identity', () {
    final frame = GmSysex.decode(stored);
    expect(frame.fromAmp, isTrue);
    expect(frame.slot, 124);
    expect(frame.isEditBuffer, isFalse);
    expect(frame.preset.values, {
      56: 30,
      21: 20,
      22: 40,
      57: 50,
      23: 60,
      24: 80,
      25: 127,
      29: 180,
      28: 0,
      4: 221,
      27: 140,
      1: 0,
      12: 10,
      63: 127,
      31: 0,
      64: 0,
      55: 0,
      30: 124,
    });
    expect(GmSysex.reportPreset(124, frame.preset), stored);
    final buffer = GmSysex.decode(switched);
    expect(buffer.isEditBuffer, isTrue);
    expect(buffer.preset.values[31], 42);
    expect(GmSysex.reportPreset(1, buffer.preset, editBuffer: true), switched);

    final mute = GmSysex.decode(
      hex('F0 00 20 44 00 10 00 0A 00 04 09 00 7F 7C F7'),
    );
    expect(mute.parameterId, 9);
    expect(mute.value, 127);
    final identity = hex('F0 7E 00 06 02 00 20 44 10 00 09 00 31 2E 31 36 F7');
    expect(GmIdentity.tryDecode(identity)?.firmware, '1.16');
    identity[10] = 6;
    expect(GmIdentity.tryDecode(identity), isNull);
    expect(GmSysex.isReadRequest(identity), isFalse);
  });

  test(
    'read allowlist matches editor request vectors, denies altered frames',
    () {
      expect(
        GmSysex.requestConfig(),
        hex('F0 00 20 44 00 10 00 09 00 10 1D F7'),
      );
      expect(GmSysex.requestBank(), hex('F0 00 20 44 00 10 00 09 00 01 0C F7'));
      expect(
        GmSysex.requestEditBuffer(),
        hex('F0 00 20 44 00 10 00 09 00 00 7F 7F 00 0D F7'),
      );
      for (final request in [
        GmSysex.requestConfig(),
        GmSysex.requestBank(),
        GmSysex.requestEditBuffer(),
        for (var i = 0; i < 128; i++) GmSysex.requestPreset(i),
      ]) {
        expect(GmSysex.isReadRequest(request), isTrue);
        for (var i = 0; i < request.length; i++) {
          final changed = request.toList();
          changed[i] ^= 1;
          expect(GmSysex.isReadRequest(changed), isFalse);
        }
      }
      final preset = GmSysex.decode(stored).preset;
      for (final blocked in [
        GmSysex.writePreset(127, preset),
        GmSysex.writeEditBuffer(preset),
        GmSysex.writeParameter(30, 0),
        GmSysex.reportParameter(56, 255),
        GmSysex.reportAck(true),
        stored,
        switched,
        hex('F0 00 20 44 00 10 00 09 00 00 01 01 00 0D F7'),
        hex('F0 00 20 44 00 10 00 09 00 00 7F 7F 01 0C F7'),
      ]) {
        expect(GmSysex.isReadRequest(blocked), isFalse);
      }
    },
  );

  test('all 8-bit values and selector combinations round trip', () {
    for (var i = 0; i < 256; i++) {
      expect(GmSysex.decode(GmSysex.reportParameter(56, i)).value, i);
      expect(GmSysex.decode(GmSysex.writeParameter(56, i)).value, i);
    }
    for (var flags = 0; flags < 80; flags++) {
      for (final gate in [0, 1]) {
        final data = List.filled(32, 0);
        data[26] = 42;
        data[30] = 64 | gate;
        data[31] = flags;
        final preset = GmPreset.fromBytes(data);
        expect(GmPreset.fromValues(preset.values, base: preset).bytes, data);
      }
    }
  });

  test('entire bank validated before use, immutable after decoding', () {
    final random = Random(4040);
    final bank = List.generate(
      128,
      (i) => GmPreset.fromBytes([
        for (var j = 0; j < 13; j++) ...[
          random.nextInt(2),
          random.nextInt(128),
        ],
        0,
        0,
        0,
        i,
        i % 2,
        i % 80,
      ]),
    );
    final bytes = GmSysex.reportBank(bank);
    expect(bytes.length, 4108);
    final decoded = GmSysex.decode(bytes);
    expect(GmSysex.reportBank(decoded.bank), bytes);
    expect(() => decoded.bank.clear(), throwsUnsupportedError);
    expect(() => decoded.bank.first.bytes[0] = 1, throwsUnsupportedError);
    bytes[4105] ^= 64;
    expect(() => GmSysex.decode(bytes), throwsFormatException);
    bytes[4105] = 0x7f;
    bytes[4106] = bytes.take(4106).reduce((a, b) => a ^ b) & 127;
    expect(() => GmSysex.decode(bytes), throwsFormatException);
    expect(() => GmSysex.reportBank(bank.sublist(1)), throwsArgumentError);
  });

  test('configuration variants and ACK candidates', () {
    final long = GmSysex.decode(GmSysex.reportConfig([31, 3, 37, 7])).config;
    expect(long.midiChannel, 16);
    expect([
      long.omni,
      long.globalMute,
      long.globalEq,
      long.globalSoak,
      long.midiLearn,
      long.speakerConnected,
      long.modified,
      long.fxAccess,
      long.modulationMuted,
    ], everyElement(isTrue));
    final short = GmSysex.decode(GmSysex.reportConfig([0, 1])).config;
    expect(short.midiChannel, isNull);
    expect(short.globalMute, isTrue);
    expect(short.modulationMuted, isFalse);
    expect(GmSysex.decode(GmSysex.reportAck(false)).acknowledged, isFalse);
    expect(
      GmSysex.decode(hex('F0 00 20 44 00 10 00 0A 00 4F 7F F7')).acknowledged,
      isTrue,
    );
  });

  test('malformed input and incomplete values rejected', () {
    for (var n = 0; n < stored.length; n++) {
      expect(() => GmSysex.decode(stored.sublist(0, n)), throwsFormatException);
    }
    expect(() => GmSysex.requestPreset(128), throwsArgumentError);
    expect(() => GmSysex.requestPreset(-1), throwsArgumentError);
    expect(() => GmSysex.writeParameter(56, 256), throwsRangeError);
    expect(() => GmPreset.fromValues({}), throwsArgumentError);
    expect(() => GmPreset.fromBytes(List.filled(32, 2)), throwsFormatException);
    expect(() => GmSysex.decode([...stored, ...stored]), throwsFormatException);
  });
}
