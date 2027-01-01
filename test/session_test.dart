import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

void main() {
  late AmpSession session;
  setUp(() => session = AmpSession());
  tearDown(() => session.dispose());

  void reportPanel() => session.receive(
    GmSysex.reportPreset(
      0,
      GmPreset.fromValues(session.rawValues),
      editBuffer: true,
    ),
  );

  test('all 128 synthetic slots traverse program and preset codecs', () async {
    session.simulate();
    expect(session.bankDump, hasLength(4108));
    for (var i = 0; i < 128; i++) {
      session.select(i);
      expect(session.slot, i);
      expect(session.values, session.bank[i]);
      expect(session.values[56], i);
      expect(session.rawValues, session.rawBank[i]);
    }
    await session.refresh();
    await session.requestConfig();
    expect(session.config?.globalMute, isFalse);
    expect(session.error, isNull);
  });

  test('editor exercises every CC with valid endpoints and partial loads', () {
    session.simulate();
    for (final param in parameters) {
      for (final value in [0, 127]) {
        session.edit(param.cc, value);
        expect(
          param.indexFor(session.values[param.cc]!),
          param.indexFor(value),
          reason: param.id,
        );
      }
    }
    session.load({56: 74, 1: 22});
    expect(session.values[52], 127);
    expect(session.values[56], 74);
    expect(() => session.edit(80, 127), throwsArgumentError);
    expect(() => session.edit(4, 128), throwsRangeError);
    expect(() => session.select(128), throwsRangeError);
  });

  test('channel-local gain and boost, shared effect levels', () {
    session.simulate();
    session.edit(56, 87);
    session.edit(64, 127);
    session.edit(31, 42);
    session.edit(56, 59);
    session.edit(28, 96);
    expect(session.values[64], 0);
    session.edit(31, 0);
    expect(session.values[56], 87);
    expect(session.values[64], 127);
    expect(session.values[28], 96);
  });

  test('full backup, exact restore, compare and atomic rejection', () {
    session.simulate();
    final original = session.bankDump!;
    session.edit(56, 67);
    expect(session.compare(original), isEmpty);
    session.store(127);
    expect(session.compare(original), [127]);
    final damaged = original.toList()..[200] ^= 1;
    expect(() => session.restore(damaged), throwsFormatException);
    expect(session.compare(original), [127]);
    session.restore(original);
    expect(session.bankDump, original);
    expect(session.values[56], 127);
    expect(() => session.bank[0]![56] = 2, throwsUnsupportedError);
    expect(() => original[0] = 0, throwsUnsupportedError);
    expect(AmpSession.encodeBank(session.rawBank.values.toList()), original);
  });

  test('low bits survive edits and comparison includes unknown bytes', () {
    session.simulate();
    final original = session.bankDump!;
    final records = GmSysex.decode(original).bank.toList();
    records[0] = GmPreset.fromBytes(
      records[0].bytes.toList()
        ..[26] = 103
        ..[1] = 1,
    );
    final modified = GmSysex.reportBank(records);
    session.restore(modified);
    expect(session.compare(original), [0]);
    expect(session.bankDump, modified);
    session.edit(22, 88);
    session.store(0);
    expect(session.rawBank[0]![56], 1);
    expect(GmSysex.decode(session.bankDump!).bank[0].bytes[26], 103);
  });

  test(
    'physical monitor never sends edits or program changes even when armed',
    () async {
      final sent = <List<int>>[];
      session.connect((bytes) async => sent.add(bytes));
      session.receive(GmSysex.reportParameter(80, 127));
      expect(session.storeArmed, isTrue);
      session.select(127);
      session.edit(56, 55);
      session.edit(30, 124);
      session.load({56: 4});
      expect(() => session.restore([]), throwsStateError);
      expect(() => session.store(0), throwsStateError);
      expect(sent, isEmpty);
      final pending = session.requestBank();
      expect(sent.single, GmSysex.requestBank());
      session.receive(sent.single);
      expect(session.reading, isTrue);
      final sim = AmpSession()..simulate();
      session.receive(sim.bankDump!);
      await pending;
      expect(session.bankDump, sim.bankDump);
      expect(session.reading, isFalse);
      session.receive(sim.bankDump!.toList()..[100] ^= 1);
      expect(session.error, isNotNull);
      expect(session.bankDump, sim.bankDump);
      sim.dispose();
      expect(sent, hasLength(1));
      session.disconnect();
      expect(session.bankDump, isNull);
    },
  );

  test('filter external channel events and process footswitch reports', () {
    session.connect((_) => throw StateError('no echo'));
    session.channel = 16;
    session.receive([0xb0, 56, 99]);
    expect(session.values[56], defaultValues[56]);
    session.receive([0xbf, 56, 99]);
    expect(session.values[56], 99);
    session.receive([0xbf, 4, 50]);
    session.receive([0xbf, 36, 64]);
    expect(session.rawValues[4], 101);
    // Standalone CC4 clears a previously set low bit even if its high
    // seven bits did not change. Full-scale CC4 is one step below 255.
    session.receive([0xbf, 4, 50]);
    expect(session.rawValues[4], 100);
    session.receive([0xbf, 4, 127]);
    expect(session.rawValues[4], 254);
    session.receive([0xbf, 36, 64]);
    expect(session.rawValues[4], 255);
    session.receive([0xcf, 123]);
    expect(session.slot, 123);
    session.receive(GmSysex.reportParameter(16, 105));
    expect(session.slot, 105);
    session.receive(GmSysex.reportParameter(56, 201));
    expect(session.values[56], 100);
    session.receive(GmSysex.reportParameter(30, 127));
    expect(session.rawValues[30], 124);
    session.receive(GmSysex.reportParameter(31, 255));
    expect(session.error, isNotNull);
    session.receive(GmSysex.writeParameter(56, 30));
    expect(session.values[56], 100);
  });

  test('delay pairs match the six wired firmware 1.16 observations', () {
    session.connect((_) async => fail('Unexpected output'));
    reportPanel();
    // Ordered samples from docs/verification.md, including the 63/64 boundary.
    for (final (high, low, code) in [
      (55, 0, 110),
      (55, 64, 111),
      (56, 63, 112),
      (56, 127, 113),
      (56, 0, 112),
      (57, 64, 115),
    ]) {
      session.receive([0xb0, 4, high]);
      session.receive([0xb0, 36, low]);
      expect(session.rawValues[4], code, reason: 'CC4=$high, CC36=$low');
    }
  });

  test('a local time edit breaks a pending CC4 and CC36 pair', () {
    session.connect((_) => throw StateError('no echo'));
    reportPanel();
    session.receive([0xb0, 4, 53]);
    session.editDelayTime(108);
    session.receive([0xb0, 36, 64]);
    expect(session.rawValues[4], 108);
    expect(session.hasLocalDraft, isTrue);
  });

  test(
    'simulator reads back every delay code without writing its bank',
    () async {
      session.simulate();
      final bank = session.bankDump!.toList();
      final start = session.rawValues;
      for (var code = 0; code < 256; code++) {
        session.editDelayTime(code);
        await session.refresh();
        expect(session.values[4], code >> 1);
        expect(session.rawValues, {...start, 4: code});
      }
      await session.requestBank();
      expect(session.bankDump, bank);
    },
  );

  test(
    'request timeout, stale failures and immediate synchronous replies',
    () async {
      final timeout = AmpSession(timeout: Duration.zero);
      timeout.connect((_) async {});
      await timeout.refresh();
      expect(timeout.error, contains('Timed out'));
      timeout.dispose();

      final stale = Completer<void>();
      session.connect((_) => stale.future);
      final pending = session.refresh();
      session.disconnect();
      await pending;
      session.connect((bytes) async {
        expect(GmSysex.isReadRequest(bytes), isTrue);
        session.receive(GmSysex.reportConfig([0, 2]));
      });
      stale.completeError(StateError('disconnected'));
      await session.requestConfig();
      expect(session.config?.delayMuted, isTrue);
      expect(session.error, isNull);
      session.connect((_) => throw StateError('send failed'));
      await session.requestBank();
      expect(session.error, contains('send failed'));
    },
  );

  test(
    'live opt-in only allows transient edits and resets per route',
    () async {
      final sent = <List<int>>[];
      Future<void> capture(List<int> message) async => sent.add(message);
      expect(() => session.enableLive(capture), throwsStateError);
      session.connect(capture);
      session.omni = true;
      session.channel = 6;
      expect(() => session.enableLive(capture), throwsStateError);
      reportPanel();
      session.enableLive(capture);
      for (final param in parameters) {
        session.edit(param.cc, 90);
      }
      session.select(4);
      session.load({57: 123});
      expect(sent.map((e) => e[1]), [
        1,
        4,
        12,
        21,
        22,
        23,
        24,
        25,
        26,
        27,
        28,
        29,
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
      expect(sent.every((e) => e.length == 3 && e.first == 0xb5), isTrue);
      sent.clear();
      session.receive([0xbf, 56, 56]);
      expect(session.values[56], 56);
      session.receive([0xb0, 80, 127]);
      expect(session.live, isFalse);
      expect(() => session.enableLive(capture), throwsStateError);
      session.edit(56, 88);
      expect(sent, isEmpty);
      session.receive([0xb0, 80, 0]);
      reportPanel();
      // Selecting a preview while Live handoffs are pending invalidates the
      // panel. A late echo cannot restore permission. Request a fresh panel.
      expect(session.panelCurrent, isFalse);
      expect(() => session.enableLive(capture), throwsStateError);
      final read = session.refresh();
      expect(sent.single, GmSysex.requestEditBuffer());
      reportPanel();
      await read;
      expect(session.panelCurrent, isTrue);
      session.enableLive(capture);
      session.connect(capture);
      expect(session.live, isFalse);
      reportPanel();
      session.enableLive((_) async => throw StateError('unplugged'));
      session.edit(56, 124);
      await Future<void>.delayed(Duration.zero);
      expect(session.live, isFalse);
      expect(session.error, contains('unplugged'));
    },
  );

  test('FSM preset echoes never replace Program Change or report an error', () {
    session.connect((_) async => fail('Unexpected output'));
    reportPanel();
    // Synthetic host-to-FSM message. Never send this fixture to a device.
    List<int> echo(int slot) {
      final data = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0, 5, 0, 4, 90, 0, slot];
      return [...data, data.fold<int>(0, (a, b) => a ^ b) & 127, 0xf7];
    }

    var updates = 0;
    session.addListener(() => updates++);
    for (var slot = 0; slot < 128; slot++) {
      session.receive(echo(slot));
    }
    expect(session.error, isNull);
    expect(updates, 0);
    expect(session.slot, 0);
    expect(session.pendingProgram, isNull);
    session.receive([0xc0, 93]);
    expect(session.pendingProgram, 93);
    final before = updates;
    session.receive(echo(93));
    session.receive(echo(2));
    expect(session.pendingProgram, 93);
    expect(updates, before);
    expect(session.error, isNull);
    // Other devices and malformed messages still use normal validation.
    for (final offset in [4, 7, 8, 9, 10, 11, 12, 13, 14]) {
      final invalid = echo(93);
      invalid[offset] ^= offset == 12 ? 128 : 1;
      if (offset < 13) {
        invalid[13] = invalid.take(13).fold<int>(0, (a, b) => a ^ b) & 127;
      }
      final previous = updates;
      session.receive(invalid);
      expect(updates, previous + 1, reason: 'byte $offset');
      expect(session.error, isNotNull, reason: 'byte $offset');
    }
  });

  test(
    'passive identity, ignored foreign messages and safe query queue',
    () async {
      final sent = <List<int>>[];
      Future<void> capture(List<int> message) async => sent.add(message);
      session.connect(capture);
      session.receive([
        0xf0,
        0x7e,
        0,
        6,
        2,
        0,
        0x20,
        0x44,
        0x10,
        0,
        9,
        0,
        ...'1.16'.codeUnits,
        0xf7,
      ]);
      expect(session.identity?.firmware, '1.16');
      session.receive([0xf0, 0x7d, 0, 0xf7]);
      expect(session.error, isNull);
      final one = session.refresh();
      final two = session.requestBank();
      session.connect(capture);
      await Future.wait([one, two]);
      expect(sent, [GmSysex.requestEditBuffer()]);
      expect(session.identity, isNull);
    },
  );

  test(
    'GM40 modulation feedback and simulator agree on every controller value',
    () {
      final model = SimulatedAmp();
      session.connect((_) async => fail('Unexpected request'));
      reportPanel();
      void seed(int code) {
        model.load({...session.rawValues, 12: code});
        session.receive(GmSysex.reportParameter(12, code));
      }

      void check(int cc, int value, int expected) {
        final bytes = [0xb0, cc, value];
        session.receive(bytes);
        final reply = GmSysex.decode(model.exchange(bytes));
        expect((reply.parameterId, reply.value), (12, expected));
        expect(session.rawValues[12], expected);
        expect(session.values[12], (expected ~/ 64) * 32);
        expect(session.values[26], modulationRateControl(expected % 64));
      }

      for (final bit in [0, 1]) {
        seed(bit);
        for (var value = 0; value <= 127; value++) {
          check(12, value, value * 2 + bit);
        }
      }
      for (var type = 0; type < 4; type++) {
        seed(type * 64);
        for (var value = 0; value <= 127; value++) {
          check(26, value, type * 64 + value ~/ 2);
        }
      }
    },
  );

  test('local modulation type edit and its wire echo both retain speed', () {
    session.edit(26, 44);
    session.edit(12, 96);
    expect(session.values[12], 96);
    expect(session.values[26], 44);
    expect(session.rawValues[12], 214);
    final sent = <List<int>>[];
    session.connect((_) async {});
    reportPanel();
    session.enableLive((bytes) async => sent.add(bytes));
    session.edit(12, 32);
    expect(sent.single, [0xb0, 12, 43]);
    session.receive(sent.single);
    expect(session.rawValues[12], 86);
    expect(session.values[26], 44);
    expect(session.values[12], 32);
    session.channel = 2;
    expect(session.live, isFalse);
  });

  test('transient switches survive channel changes but reset on recall', () {
    session.simulate();
    session.edit(54, 0);
    session.edit(7, 53);
    session.edit(31, 84);
    expect(session.values[54], 0);
    expect(session.values[7], 53);
    session.select(0);
    expect(session.values[54], 127);
    expect(session.values[7], 127);
  });

  test('live controls are revoked when previewing a different local sound', () {
    final sent = <List<int>>[];
    Future<void> capture(List<int> message) async => sent.add(message);
    session.connect(capture);
    for (final preview in <void Function()>[
      () => session.select(64),
      () => session.loadRaw(session.rawValues),
      () => session.load({56: 12}),
    ]) {
      reportPanel();
      session.enableLive(capture);
      preview();
      session.edit(56, 47);
      expect(session.live, isFalse);
      expect(sent, isEmpty);
    }
  });
}
