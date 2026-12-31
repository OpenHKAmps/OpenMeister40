import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi.dart';
import 'package:openmeister40/protocol/settings.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';

import 'support/fake_midi_driver.dart';

class _Wireless implements WmiLink {
  final sent = <List<int>>[];
  final input = StreamController<List<int>>();
  @override
  Stream<List<int>> get messages => input.stream;
  @override
  void close() => unawaited(input.close());
  @override
  Future<void> write(List<int> bytes) async => sent.add(bytes);
}

void main() {
  late FakeMidiDriver driver;
  late MidiTransport transport;
  final preset = GmPreset.fromBytes(List.filled(32, 0));
  final first = GmSysex.writePreset(0, preset);
  final last = GmSysex.writePreset(127, preset);
  void receive(List<int> message) =>
      driver.sources.add((id: 'A', bytes: message));

  setUp(() async {
    driver = FakeMidiDriver();
    transport = MidiTransport.rehearsal(driver: driver);
    await transport.refresh();
    await transport.connect('A', 'A');
  });
  tearDown(() async {
    transport.dispose();
    await driver.sources.close();
    await driver.setup.close();
  });

  test(
    'PC and mute/soak writes require one exact, single-use permit each',
    () async {
      for (final message in [
        [0xcf, 127],
        for (final v in [0, 127]) [0xb0, 9, v],
        for (final v in [0, 31, 62, 93, 124]) [0xbf, 30, v],
      ]) {
        final before = driver.writes.length;
        await expectLater(transport.send(message), throwsStateError);
        await expectLater(transport.sendControl(message), throwsStateError);
        final mutable = [message.toList()];
        final plan = transport.prepareWrite(mutable);
        mutable.single[1] = 99;
        mutable.clear();
        expect(plan.messages.single, message);
        expect(plan.messages.clear, throwsUnsupportedError);
        expect(() => plan.messages.single[1] = 80, throwsUnsupportedError);
        final permit = plan.authorize();
        expect(plan.authorize, throwsStateError);
        expect(driver.writes.length, before);
        await permit.send(message);
        await expectLater(permit.send(message), throwsStateError);
        expect(driver.writes.length, before + 1);
        expect(driver.writes.last.bytes, message);
        expect(permit.active, isFalse);
      }
    },
  );

  test(
    'rejects unknown, malformed, reversed, mixed and duplicate commands',
    () {
      for (final batch in <List<List<int>>>[
        [],
        [[]],
        [
          [0xc0, -1],
        ],
        [
          [0xc0, 128],
        ],
        [
          [0xc0, 12, 0xc0, 5],
        ],
        [
          [0xb0, 80, 127],
        ],
        [
          [0xb0, 9, 1],
        ],
        [
          [0xb1, 30, 127],
        ],
        [
          [0xb1, 56, 38],
        ],
        [GmSysex.reportPreset(1, preset)],
        [GmSysex.writeEditBuffer(preset)],
        [GmSysex.requestPreset(0)],
        [GmSysex.writeParameter(30, 1)],
        [
          GmSysex.configFrame([0, 0], fromAmp: false),
        ],
        [first.toList()..[2] = 1],
        [first.toList()..[45] ^= 1],
        [last, first],
        [first, first],
        [
          first,
          [0xc0, 0],
        ],
        List.filled(129, first),
      ]) {
        expect(() => transport.prepareWrite(batch), throwsFormatException);
      }
      expect(driver.writes, isEmpty);
    },
  );

  test(
    'config requires exact previous long report and preserved unrelated bits',
    () async {
      final report = GmSysex.reportConfig([2, 1, 1, 7]);
      final write = GmSettings.edit(
        GmSysex.decode(report).config,
        globalEq: true,
      );
      expect(() => transport.prepareWrite([write]), throwsStateError);
      receive(report);
      for (final invalid in [
        [2, 0, 1, 0],
        [2, 1, 0, 0],
        [2, 1, 1, 7],
      ]) {
        expect(
          () => transport.prepareWrite([
            GmSysex.configFrame(invalid, fromAmp: false),
          ]),
          throwsFormatException,
        );
      }
      final stale = transport.prepareWrite([write]);
      receive(GmSysex.reportConfig([4, 1, 1, 7]));
      expect(stale.authorize, throwsStateError);
      receive(report);
      final permit = transport.prepareWrite([write]).authorize();
      await permit.send(write);
      permit.close();
      expect(driver.writes.single.bytes, write);
      await transport.disconnect();
      await transport.connect('A', 'A');
      expect(() => transport.prepareWrite([write]), throwsStateError);
    },
  );

  test(
    'mismatch cancels a plan, blocked commands never reach the wire',
    () async {
      final permit = transport.prepareWrite([first, last]).authorize();
      expect(() => transport.prepareWrite([first]), throwsStateError);
      await expectLater(transport.sendControl([0xb0, 56, 1]), throwsStateError);
      await expectLater(permit.send(last), throwsStateError);
      await expectLater(permit.send(first), throwsStateError);
      await expectLater(
        permit.exchange(GmSysex.requestBank()),
        throwsStateError,
      );
      expect(driver.writes, isEmpty);
    },
  );

  test(
    'cancel, supersession, Store and connection changes invalidate approval',
    () async {
      final stale = transport.prepareWrite([first]);
      final dismissed = transport.prepareWrite([last]);
      expect(stale.authorize, throwsStateError);
      dismissed.cancel();
      expect(dismissed.authorize, throwsStateError);
      final pc = [0xc0, 11];
      final armed = transport.prepareWrite([pc]).authorize();
      receive(GmSysex.reportParameter(80, 127));
      await expectLater(armed.send(pc), throwsStateError);
      expect(() => transport.prepareWrite([pc]), throwsStateError);
      receive(GmSysex.reportParameter(80, 0));
      final interrupted = transport.prepareWrite([first, last]).authorize();
      receive([0xb0, 80, 127]);
      receive([0xb0, 80, 0]);
      await expectLater(interrupted.send(first), throwsStateError);
      final unplugged = transport.prepareWrite([first]);
      await transport.disconnect();
      await transport.connect('A', 'A');
      expect(unplugged.routeRevision, isNot(transport.routeRevision));
      expect(unplugged.authorize, throwsStateError);
      final prior = transport.prepareWrite([first]).authorize();
      await transport.disconnect();
      await transport.connect('A', 'A');
      await expectLater(prior.send(first), throwsStateError);
      final changed = transport.prepareWrite([last]).authorize();
      driver.setup.add(null);
      await expectLater(changed.send(last), throwsStateError);
      expect(driver.writes, isEmpty);
    },
  );

  test('never replays on error or submits concurrent writes', () async {
    final gate = Completer<void>();
    driver.onWrite = (_) => gate.future;
    final permit = transport.prepareWrite([first, last]).authorize();
    final attempted = permit.send(first);
    await expectLater(permit.send(last), throwsStateError);
    gate.complete();
    await expectLater(attempted, throwsStateError);
    expect(driver.writes.length, 1);
    driver.onWrite = (_) => throw StateError('Uncertain delivery');
    final retry = transport.prepareWrite([first]).authorize();
    await expectLater(retry.send(first), throwsStateError);
    expect(transport.connected, isFalse);
    await transport.reconnect();
    expect(transport.connected, isTrue);
    await expectLater(retry.send(first), throwsStateError);
    expect(driver.writes.length, 2);
  });

  test('bank transfer under one permit writes each changed slot once with readbacks', () async {
    final bank = List.filled(128, preset);
    final original = GmSysex.reportBank(bank);
    final target = GmSysex.reportBank(
      List.generate(
        128,
        (slot) => GmPreset.fromBytes(
          List.filled(32, 0)
            ..[0] = 1
            ..[1] = slot,
        ),
      ),
    );
    final plan = TransferPlan(before: original, target: target);
    expect(plan.messages.length, 128);
    final permit = transport.prepareWrite(plan.messages).authorize();
    final transfer = BankTransfer(
      plan,
      send: permit.exchange,
      isCurrent: () => permit.active,
    );
    final sub = transport.messages.listen(transfer.receive);
    addTearDown(sub.cancel);
    driver.onWrite = (message) {
      final request = GmSysex.decode(message);
      if (request.command == 1) {
        receive(GmSysex.reportBank(bank));
      } else if (request.command == 0) {
        receive(GmSysex.reportPreset(request.slot, bank[request.slot]));
      } else {
        bank[request.slot] = request.preset;
        receive(GmSysex.reportAck(true));
      }
    };
    final result = await transfer.run();
    permit.close();
    expect(result.success, isTrue, reason: result.error);
    expect(result.readback, target);
    expect(
      driver.writes
          .where((p) => !GmSysex.isReadRequest(p.bytes))
          .map((p) => p.bytes),
      plan.messages,
    );
  });

  testWidgets('WMI heartbeat pauses through final verification', (
    tester,
  ) async {
    final link = _Wireless();
    final wireless = MidiTransport.rehearsal(
      driver: driver,
      openWireless: (host, port) async => link,
    );
    await wireless.connectWmi('fixture.invalid');
    final permit = wireless.prepareWrite([first]).authorize();
    await permit.send(first);
    await tester.pump(const Duration(seconds: 11));
    expect(link.sent, [first]);
    await permit.exchange(GmSysex.requestPreset(0));
    permit.close();
    await tester.pump(const Duration(seconds: 5));
    expect(link.sent, [
      first,
      GmSysex.requestPreset(0),
      GmSysex.requestConfig(),
    ]);
    wireless.dispose();
  }, skip: kIsWeb);
}
