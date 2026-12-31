import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'support/fake_midi_driver.dart';

class _DelayedLink implements WmiLink {
  final input = StreamController<List<int>>.broadcast(sync: true);
  final writes = <List<int>>[];
  final flush = Completer<void>();

  @override
  Stream<List<int>> get messages => input.stream;

  @override
  Future<void> write(List<int> bytes) {
    writes.add(bytes);
    return flush.future;
  }

  @override
  void close() => unawaited(input.close());
}

class _NetworkDriver extends FakeMidiDriver {
  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort('A', 'Network', canReceive: true, canSend: true, wireless: true),
  ];
}

void main() {
  late FakeMidiDriver driver;
  late MidiTransport route;
  const control = [0xb0, 29, 12];
  const pc = [0xc0, 24];
  void receive(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));

  setUp(() async {
    driver = FakeMidiDriver();
    route = MidiTransport.rehearsal(driver: driver);
    await route.refresh();
    await route.connect('A', 'A');
  });

  tearDown(() async {
    route.dispose();
    await driver.setup.close();
    await driver.sources.close();
  });

  test(
    'only the active permit can send its frozen channel and subset',
    () async {
      expect(() => route.beginLive(channel: 0), throwsArgumentError);
      expect(() => route.beginLive(channel: 17), throwsArgumentError);
      for (final invalid in [
        <int>{},
        {29, 30},
        {80},
        {-1},
      ]) {
        expect(
          () => route.beginLive(channel: 1, controllers: invalid),
          throwsArgumentError,
        );
      }
      final allowed = {29};
      final permit = route.beginLive(channel: 1, controllers: allowed);
      allowed.add(56);
      expect(() => permit.controllers.add(56), throwsUnsupportedError);
      await expectLater(route.sendControl(control), throwsStateError);
      await expectLater(route.send(control), throwsStateError);
      await permit.send(control);
      await expectLater(permit.send([0xb0, 56, 4]), throwsStateError);
      expect(permit.active, isFalse);
      await expectLater(permit.send(control), throwsStateError);
      final next = route.beginLive(channel: 2);
      await expectLater(next.send(control), throwsStateError);
      expect(next.active, isFalse);
      expect(driver.writes.single.bytes, control);
    },
  );

  test(
    'serial native dispatch snapshots data and drops revoked backlog',
    () async {
      var revoked = 0;
      final live = route.beginLive(channel: 1, onRevoked: () => revoked++);
      final block = Completer<void>();
      driver.onWrite = (_) => block.future;
      final first = live.send(control);
      final second = live.send([0xb0, 29, 2]);
      final third = live.send([0xb0, 29, 3]);
      final checks = [
        for (final result in [first, second, third])
          expectLater(result, throwsStateError),
      ];
      expect(driver.writes.length, 1);
      route.revokeLive();
      route.revokeLive();
      expect(revoked, 1);
      final next = route.beginLive(channel: 1);
      final buffer = [0xb0, 29, 91];
      final fresh = next.send(buffer);
      buffer[1] = 30;
      live.close();
      expect(next.active, isTrue);
      expect(driver.writes.length, 1);
      block.complete();
      await Future.wait(checks);
      await fresh;
      expect(driver.writes.map((w) => w.bytes), [
        control,
        [0xb0, 29, 91],
      ]);
      expect(route.counts.value.sent, 2);
      expect(route.connected, isTrue);
    },
  );

  test(
    'proposal, replacement, topology and reconnect revoke old callbacks',
    () async {
      var revoked = 0;
      MidiLivePermit begin() =>
          route.beginLive(channel: 1, onRevoked: () => revoked++);
      final first = begin();
      final second = begin();
      await expectLater(first.send(control), throwsStateError);
      final proposal = route.prepareWrite([pc]);
      expect(begin, throwsStateError);
      await expectLater(second.send(control), throwsStateError);
      final permit = proposal.authorize();
      expect(begin, throwsStateError);
      permit.close();
      final beforeChange = begin();
      driver.setup.add(null);
      expect(beforeChange.active, isFalse);
      expect(begin, throwsStateError);
      await route.disconnect();
      await route.connect('A', 'A');
      final prior = begin();
      await route.disconnect();
      await route.connect('A', 'A');
      final active = begin();
      await expectLater(prior.send(control), throwsStateError);
      expect(revoked, 4);
      active.close();
      expect(revoked, 4);
      expect(driver.writes, isEmpty);
    },
  );

  test(
    'Store or program movement revokes Live even if later cleared',
    () async {
      for (final event in [
        [0xb0, 80, 127],
        GmSysex.reportParameter(80, 127),
        pc,
        [0xb0, 16, 1],
        GmSysex.reportParameter(16, 5),
      ]) {
        final live = route.beginLive(channel: 1);
        receive(event);
        expect(live.active, isFalse);
        if (event[1] == 80 || event.length > 3 && event[10] == 80) {
          expect(() => route.beginLive(channel: 1), throwsStateError);
          receive(GmSysex.reportParameter(80, 0));
        }
        await expectLater(live.send(control), throwsStateError);
      }
      expect(driver.writes, isEmpty);
    },
  );

  test('other channels cannot clear STORE on a shared MIDI route', () async {
    final live = route.beginLive(channel: 1);
    receive([0xb0, 80, 127]);
    receive([0xbf, 80, 0]);
    expect(() => route.beginLive(channel: 1), throwsStateError);
    expect(() => route.prepareWrite([pc]), throwsStateError);
    receive([0xb0, 80, 0]);
    await expectLater(live.send(control), throwsStateError);
    receive(GmSysex.reportParameter(80, 127));
    receive([0xb0, 80, 0]);
    expect(() => route.beginLive(channel: 1), throwsStateError);
    receive(GmSysex.reportParameter(80, 0));
    route.beginLive(channel: 1).close();
    expect(driver.writes, isEmpty);
  });

  test('failed delivery drops remaining edits without replay', () async {
    final live = route.beginLive(channel: 1);
    driver.onWrite = (_) => throw StateError('unavailable');
    await Future.wait([
      expectLater(live.send(control), throwsStateError),
      expectLater(live.send(control), throwsStateError),
    ]);
    expect(route.connected, isFalse);
    await route.reconnect();
    expect(route.connected, isTrue);
    expect(live.active, isFalse);
    expect(driver.writes.length, 1);
  });

  test(
    'GM36 and recognized wireless ports do not gain default grants',
    () async {
      final network = _NetworkDriver();
      final midi = MidiTransport(driver: network);
      final beta = MidiTransport.gm36(driver: network);
      addTearDown(() async {
        midi.dispose();
        beta.dispose();
        await network.sources.close();
        await network.setup.close();
      });
      await midi.refresh();
      await midi.connect('A', 'A');
      expect(midi.ports.single.wired, isFalse);
      expect(() => midi.beginLive(channel: 1), throwsStateError);
      expect(
        () =>
            midi.beginLive(channel: 1, allowWireless: true, controllers: {29}),
        throwsStateError,
      );
      expect(() => midi.prepareWrite([pc]), throwsStateError);
      await midi.disconnect();
      await beta.refresh();
      await beta.connect('A', 'A');
      expect(
        () => beta.beginLive(channel: 1, allowWireless: true),
        throwsStateError,
      );
      expect(network.writes, isEmpty);
    },
  );

  test(
    'queued wireless controls are rechecked after a blocked read flush',
    () async {
      final link = _DelayedLink();
      final wireless = MidiTransport.rehearsal(
        driver: driver,
        openWireless: (_, _) async => link,
      );
      addTearDown(wireless.dispose);
      await wireless.connectWmi('fake.invalid');
      expect(() => wireless.beginLive(channel: 1), throwsStateError);
      final live = wireless.beginLive(channel: 1, allowWireless: true);
      final read = GmSysex.requestEditBuffer();
      final pending = wireless.send(read);
      final delayed = expectLater(live.send(control), throwsStateError);
      expect(link.writes, [read]);
      link.input.add([0xb0, 80, 127]);
      link.flush.complete();
      await pending;
      await delayed;
      expect(link.writes, [read]);
      expect(wireless.connected, isTrue);
      expect(wireless.counts.value.sent, 1);
    },
    skip: kIsWeb,
  );
}
