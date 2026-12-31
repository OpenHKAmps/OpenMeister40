import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/settings.dart';
import 'package:openmeister40/protocol/sysex.dart';

GmConfig _report(List<int> bytes) =>
    GmSysex.decode(GmSysex.reportConfig(bytes)).config;

List<int> _write(List<int> bytes) => GmSysex.configFrame(bytes, fromAmp: false);

void main() {
  test('published long fixture and independent candidate write vector', () {
    // HughAndKettle ControlReportTest.kt, see docs/capture-notice.txt.
    // The source supplies the inside bytes. F0 and F7 delimit the message.
    const report = [
      0xf0,
      0x00,
      0x20,
      0x44,
      0x00,
      0x10,
      0x00,
      0x0a,
      0x00,
      0x50,
      0x10,
      0x00,
      0x20,
      0x01,
      0x6f,
      0xf7,
    ];
    final base = GmSysex.decode(report).config;
    expect(base.compact, isFalse);
    expect(base.omni, isTrue);
    expect(base.midiChannel, 1);
    expect(base.globalSoak, isTrue);
    expect(base.globalEq, isFalse);
    expect(base.speakerConnected, isTrue);
    final message = GmSettings.edit(base, midiChannel: 16, globalEq: true);
    expect(message, [
      0xf0,
      0x00,
      0x20,
      0x44,
      0x00,
      0x10,
      0x00,
      0x09,
      0x00,
      0x50,
      0x1f,
      0x00,
      0x24,
      0x00,
      0x66,
      0xf7,
    ]);
    expect(GmSettings.isWrite(message), isTrue);
    expect(GmSysex.isReadRequest(message), isFalse);
    expect(GmSettings.apply(base, message).bytes, [31, 0, 36, 1]);
    expect(base.bytes, [16, 0, 32, 1]);
    expect(() => base.bytes[0] = 0, throwsUnsupportedError);
  });

  test(
    'all channels and combinations preserve unrelated mute and Learn bits',
    () {
      for (var channel = 1; channel <= 16; channel++) {
        for (var flags = 0; flags < 16; flags++) {
          final base = _report([0, channel - 1, flags & 1, 7]);
          final message = GmSettings.edit(
            base,
            midiChannel: channel,
            omni: flags & 2 != 0,
            globalEq: flags & 4 != 0,
            globalSoak: flags & 8 != 0,
          );
          final actual = GmSettings.apply(base, message);
          expect(actual.midiChannel, channel);
          expect(actual.omni, flags & 2 != 0);
          expect(actual.globalEq, flags & 4 != 0);
          expect(actual.globalSoak, flags & 8 != 0);
          expect(actual.midiLearn, flags & 1 != 0);
          expect(actual.bytes[1], channel - 1);
          expect(actual.bytes[3], 7);
          expect(message[13], 0);
          expect(GmSettings.edit(actual), message);
        }
      }
    },
  );

  test('compact layout inverts two flags and cannot carry MIDI settings', () {
    final base = _report([3, 12]);
    final message = GmSettings.edit(base, globalSoak: true);
    expect(message, [
      0xf0,
      0x00,
      0x20,
      0x44,
      0x00,
      0x10,
      0x00,
      0x09,
      0x00,
      0x50,
      0x02,
      0x0c,
      0x53,
      0xf7,
    ]);
    expect(GmSettings.isWrite(message), isTrue);
    final next = GmSettings.apply(base, message);
    expect(next.globalSoak, isTrue);
    expect(next.globalEq, isFalse);
    expect(next.globalMute, isFalse);
    expect(next.modulationMuted, isTrue);
    expect(next.midiChannel, isNull);
    expect(GmSettings.edit(next, globalEq: true), _write([0, 12]));
    expect(() => GmSettings.edit(base, midiChannel: 1), throwsUnsupportedError);
    expect(() => GmSettings.edit(base, omni: false), throwsUnsupportedError);
    expect(
      () => GmSettings.apply(base, _write([3, 12, 0, 0])),
      throwsFormatException,
    );
  });

  test('reject altered mutes, Learn, unknown bits and status injection', () {
    final base = _report([16, 1, 4, 7]);
    for (final channel in [0, 17]) {
      expect(
        () => GmSettings.edit(base, midiChannel: channel),
        throwsRangeError,
      );
    }
    for (final payload in [
      [16, 2, 4, 0],
      [16, 1, 5, 0],
      [16, 1, 4, 1],
    ]) {
      expect(
        () => GmSettings.apply(base, _write(payload)),
        throwsFormatException,
      );
    }
    for (final raw in [
      [32, 1, 4, 0],
      [16, 16, 4, 0],
      [16, 1, 2, 0],
      [16, 1, 4, 8],
      [4, 0],
      [0, 16],
    ]) {
      final unknown = _report(raw);
      expect(GmSettings.canEdit(unknown), isFalse);
      expect(() => GmSettings.edit(unknown), throwsFormatException);
      expect(GmSettings.isWrite(_write(raw)), isFalse);
      expect(unknown.bytes, raw);
    }
    expect(GmSettings.isWrite(_write([16, 1, 4, 1])), isFalse);
  });

  test(
    'a report, damaged message, or echoed command cannot confirm a write',
    () {
      final base = _report([0, 0, 0, 0]);
      final message = GmSettings.edit(base, globalEq: true);
      final echo = GmSysex.decode(message).config;
      final expected = GmSettings.apply(base, message);
      expect(GmSettings.canEdit(echo), isFalse);
      expect(GmSettings.matches(expected, echo), isFalse);
      expect(GmSettings.matches(expected, base), isFalse);
      expect(GmSettings.matches(expected, _report([1, 0])), isFalse);
      expect(GmSettings.matches(expected, _report([0, 0, 4, 7])), isTrue);
      expect(GmSettings.matches(expected, _report([0, 1, 4, 7])), isFalse);
      expect(GmSettings.matches(expected, _report([0, 0, 5, 7])), isFalse);
      expect(() => GmSettings.edit(echo), throwsFormatException);
      final damaged = message.toList();
      damaged[14] ^= 1;
      for (final bytes in <List<int>>[
        [],
        damaged,
        GmSysex.requestConfig(),
        GmSysex.reportConfig(base.bytes),
        GmSysex.writeParameter(30, 31),
      ]) {
        expect(GmSettings.isWrite(bytes), isFalse);
        expect(() => GmSettings.apply(base, bytes), throwsFormatException);
      }
    },
  );
}
