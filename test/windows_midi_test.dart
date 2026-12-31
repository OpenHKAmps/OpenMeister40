import 'package:flutter/foundation.dart';
// Exercise the pinned plugin's actual parser without loading WinMM. A plugin
// upgrade must recheck both the import location and its framing behavior.
// ignore: implementation_imports
import 'package:flutter_midi_command_windows/src/windows_sysex_assembler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/gm36.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'support/fake_midi_driver.dart';

/// Distinguishable records make reordered slots and lost opaque bits visible.
final _records = List.generate(
  128,
  (slot) => GmPreset.fromBytes(
    List.filled(32, 0)
      ..[1] = slot
      ..[26] = 127 - slot
      ..[30] = slot,
  ),
);

final _deluxe = GmSysex.reportBank(_records);
final _beta = Gm36Sysex.reportBank(_records.reversed.toList());

void main() {
  for (final (model, bank) in [('GM40', _deluxe), ('GM36', _beta)]) {
    test('$model survives every two-chunk Windows bank split', () {
      final parser = WindowsSysExAssembler();
      expect(bank.length, 4108);
      for (var split = 1; split < bank.length; split++) {
        final first = parser.add(Uint8List.sublistView(bank, 0, split));
        final second = parser.add(Uint8List.sublistView(bank, split));
        if (first.isNotEmpty ||
            second.length != 1 ||
            !listEquals(second.single, bank)) {
          fail('$model changed at split $split');
        }
      }
    });
  }

  test(
    'interleaved devices stay separate on a split input/output route',
    () async {
      final driver = FakeMidiDriver();
      final transport = MidiTransport(driver: driver);
      addTearDown(() async {
        transport.dispose();
        await driver.sources.close();
        await driver.setup.close();
      });
      await transport.refresh();
      await transport.connect('B', 'C');
      final received = <List<int>>[];
      final subscription = transport.messages.listen(received.add);
      addTearDown(subscription.cancel);
      final controller = WindowsSysExAssembler();
      final other = WindowsSysExAssembler();
      final completed = <String>[];
      for (var i = 0; i < _deluxe.length; i++) {
        for (final (id, parser, bank) in [
          ('A', other, _beta),
          ('B', controller, _deluxe),
        ]) {
          for (final bytes in parser.add(
            Uint8List.sublistView(bank, i, i + 1),
          )) {
            completed.add(id);
            if (id == 'A') expect(bytes, _beta);
            driver.sources.add((id: id, bytes: bytes));
          }
        }
      }
      expect(completed, ['A', 'B']);
      expect(received.single, _deluxe);
      expect(
        GmSysex.decode(received.single).bank.last.bytes,
        _records.last.bytes,
      );
      expect(() => Gm36Sysex.decode(received.single), throwsFormatException);
      expect(transport.counts.value, (received: 1, sent: 0));
      expect(driver.writes, isEmpty);
    },
  );

  test('back-to-back banks straddle the plugin input buffer', () {
    // WindowsMidiDevice in 1.4.0 allocates 8192 bytes per input buffer.
    // Two bank frames need 8216. Preserve the start of the second frame.
    final parser = WindowsSysExAssembler();
    final both = Uint8List.fromList([..._deluxe, ..._beta]);
    expect(parser.add(Uint8List.sublistView(both, 0, 8192)), [_deluxe]);
    expect(parser.add(Uint8List.sublistView(both, 8192)), [_beta]);
  });

  test('reset drops a partial bank and later reports retain order', () {
    final parser = WindowsSysExAssembler();
    expect(parser.add(Uint8List.sublistView(_deluxe, 0, 1000)), isEmpty);
    parser.reset();
    expect(parser.add(Uint8List.sublistView(_deluxe, 1000)), isEmpty);
    expect(parser.add(Uint8List(0)), isEmpty);
    final config = GmSysex.reportConfig([0, 0, 0, 0]);
    final panel = GmSysex.reportPreset(0, _records[27], editBuffer: true);
    final messages = parser.add(Uint8List.fromList([...config, ...panel]));
    expect(messages, [config, panel]);
    expect(GmSysex.decode(messages.last).isEditBuffer, isTrue);
  });

  test('bad bank data stays invalid after Windows reassembly', () {
    final parser = WindowsSysExAssembler();
    final damaged = Uint8List.fromList(_beta);
    damaged[11] ^= 1;
    final messages = parser.add(Uint8List.fromList([...damaged, ..._beta]));
    expect(messages, hasLength(2));
    expect(() => Gm36Sysex.decode(messages.first), throwsFormatException);
    final valid = Gm36Sysex.decode(messages.last);
    expect(valid.bank.first.bytes, _records.last.bytes);
    expect(valid.bank.last.bytes, _records.first.bytes);
  });

  test('a repaired terminator cannot prove an intact wire transfer', () {
    final parser = WindowsSysExAssembler();
    // A missing F7 alone is invisible downstream in version 1.4.0. Keep this
    // limitation explicit until a driver exposes raw framing or repair flags.
    expect(
      parser.add(Uint8List.sublistView(_deluxe, 0, _deluxe.length - 1)),
      isEmpty,
    );
    final next = GmSysex.reportConfig([0, 0, 0, 0]);
    final messages = parser.add(next);
    expect(messages, [_deluxe, next]);
    expect(GmSysex.decode(messages.first).bank, hasLength(128));
  });
}
