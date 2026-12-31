import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';

import 'support/fake_midi_driver.dart';

/// Synthetic panel and parameter reports only. The two offsets reproduce one
/// observed ordering relative to TX, not deadlines or protocol guarantees.
const _echoAt = Duration(microseconds: 11854);
const _reportAt = Duration(microseconds: 117763);

void main() {
  late FakeMidiDriver driver;
  late MidiTransport midi;
  late AmpSession amp;
  late StreamSubscription<List<int>> subscription;

  void routeChanged() {
    if (midi.connected && !amp.connected) {
      amp.connect(midi.send);
    } else if (!midi.connected && amp.connected) {
      amp.disconnect();
    }
  }

  void input(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));
  void report(int raw) => input(GmSysex.reportParameter(29, raw));
  void panel(int raw) {
    final preset = GmPreset.fromValues({...amp.rawValues, 29: raw});
    input(GmSysex.reportPreset(0, preset, editBuffer: true));
  }

  Future<MidiLivePermit> start(
    int raw, {
    Set<int> controllers = const {29},
  }) async {
    await midi.refresh();
    await midi.connect('A', 'A');
    driver.onWrite = (request) {
      expect(request, GmSysex.requestEditBuffer());
      panel(raw);
    };
    await amp.refresh();
    driver.onWrite = null;
    expect(driver.writes.single.bytes, GmSysex.requestEditBuffer());
    driver.writes.clear();
    expect(amp.panelCurrent, isTrue);
    expect(amp.rawValues[29], raw);
    expect(amp.live, isFalse);
    final permit = midi.beginLive(
      channel: amp.channel,
      controllers: controllers,
      onRevoked: amp.disableLive,
    );
    addTearDown(permit.close);
    amp.enableLive(
      permit.send,
      onClose: permit.close,
      controllers: permit.controllers,
    );
    expect(permit.active, isTrue);
    expect(driver.writes, isEmpty);
    return permit;
  }

  void expectOnlyEdit(int value) {
    expect(driver.writes.single.id, 'A');
    expect(driver.writes.single.bytes, [0xb0, 29, value]);
  }

  setUp(() {
    driver = FakeMidiDriver();
    amp = AmpSession();
    midi = MidiTransport.rehearsal(driver: driver)..addListener(routeChanged);
    subscription = midi.messages.listen(amp.receive);
  });
  tearDown(() async {
    await subscription.cancel();
    midi.removeListener(routeChanged);
    midi.dispose();
    amp.dispose();
    await driver.sources.close();
    await driver.setup.close();
  });

  testWidgets('disabling a Reverb-only session drops queued edits', (
    tester,
  ) async {
    final permit = await start(12);
    amp.edit(56, 44);
    expect(driver.writes, isEmpty);
    expect(amp.live, isTrue);
    final pending = Completer<void>();
    driver.onWrite = (_) => pending.future;
    amp.edit(29, 30);
    amp.edit(29, 31);
    expectOnlyEdit(30);
    expect(() => amp.storeValues, throwsStateError);
    amp.disableLive();
    expect(permit.active, isFalse);
    expect(amp.panelCurrent, isFalse);
    expect(amp.hasStoreSource, isFalse);
    expect(amp.hasLocalDraft, isFalse);
    expect(() => amp.enableLive(permit.send), throwsStateError);
    pending.complete();
    await tester.pump();
    expectOnlyEdit(30);
    await expectLater(permit.send([0xb0, 29, 32]), throwsStateError);
    expect(amp.live, isFalse);
    expect(amp.error, isNull);
  });

  testWidgets('canceling linked Reverb cannot override later bypass evidence', (
    tester,
  ) async {
    await start(42, controllers: const {29, 54});
    input(GmSysex.reportConfig([16, 8, 0, 1]));
    expect(amp.values[54], 0);
    final gate = Completer<void>();
    driver.onWrite = (_) => gate.future;
    // A level change from a bypassed effect queues its paired switch.
    amp.edit(29, 50);
    amp.edit(54, 127);
    expectOnlyEdit(50);
    midi.revokeLive();
    expect(amp.panelCurrent, isFalse);
    expect(amp.hasStoreSource, isFalse);
    input(GmSysex.reportConfig([16, 8, 0, 1]));
    expect(amp.values[54], 0);
    panel(99);
    expect(amp.panelCurrent, isFalse, reason: 'Unrequested panel');
    driver.onWrite = (request) {
      expect(request, GmSysex.requestEditBuffer());
      panel(100);
    };
    await amp.refresh();
    expect(amp.panelCurrent, isTrue);
    expect(amp.rawValues[29], 100);
    expect(amp.values[54], 0);
    expect(amp.storeValues[29], 0);
    amp.edit(29, 65);
    gate.complete();
    await tester.pump();
    expect(amp.panelCurrent, isTrue);
    expect(amp.hasLocalDraft, isTrue);
    expect(amp.values[29], 65);
    expect(driver.writes.map((event) => event.bytes), [
      [0xb0, 29, 50],
      GmSysex.requestEditBuffer(),
    ]);
  });

  testWidgets('a canceled native delay cannot settle a newer Live handoff', (
    tester,
  ) async {
    await start(42);
    amp.disableLive();
    final first = Completer<void>();
    amp.enableLive(
      (_) async => fail('Unexpected CC'),
      sendDelayTime: (_) => first.future,
    );
    amp.editDelayTime(93);
    amp.disableLive();
    expect(amp.panelCurrent, isFalse);
    driver.onWrite = (_) => panel(100);
    await amp.refresh();
    final second = Completer<void>();
    amp.enableLive((_) => second.future);
    amp.edit(29, 88);
    first.complete();
    await tester.pump();
    expect(amp.live, isTrue);
    expect(() => amp.storeValues, throwsStateError);
    second.complete();
    await tester.pump();
    amp.disableLive();
    expect(amp.panelCurrent, isTrue);
    expect(amp.hasStoreSource, isTrue);
    expect(amp.storeValues[29], amp.rawValues[29]);
  });

  testWidgets('a failed handoff requires an explicit panel read', (
    tester,
  ) async {
    await start(42);
    amp.disableLive();
    amp.enableLive((_) async => throw StateError('driver failed'));
    amp.edit(29, 100);
    await tester.pump();
    expect(amp.live, isFalse);
    expect(amp.panelCurrent, isFalse);
    expect(amp.hasStoreSource, isFalse);
    expect(amp.error, contains('driver failed'));
  });

  testWidgets('an interrupted knob leaves a delivered bypass intact', (
    tester,
  ) async {
    await start(88, controllers: const {29, 54});
    amp.edit(54, 0);
    await tester.pump();
    final gate = Completer<void>();
    driver.onWrite = (_) => gate.future;
    amp.edit(29, 90);
    amp.disableLive();
    gate.complete();
    await tester.pump();
    driver.onWrite = (_) => panel(90);
    await amp.refresh();
    expect(amp.panelCurrent, isTrue);
    expect(amp.values[54], 0);
    expect(amp.storeValues[29], 0);
  });

  testWidgets('one Reverb edit, wired echo, native report and rollback', (
    tester,
  ) async {
    await start(42);
    amp.edit(29, 20);
    expectOnlyEdit(20);
    await tester.pump(_echoAt);
    input([0xb0, 29, 20]);
    expect(amp.values[29], 20);
    expectOnlyEdit(20);
    await tester.pump(_reportAt - _echoAt);
    report(40);
    expect(amp.rawValues[29], 40);
    expect(amp.values[29], 20);
    expect(amp.live, isTrue);
    expectOnlyEdit(20);

    // Rollback is incoming evidence. The test issues no second control.
    report(42);
    expect(amp.rawValues[29], 42);
    expect(amp.values[29], 21);
    await tester.pump(const Duration(seconds: 8));
    expectOnlyEdit(20);
    expect(midi.counts.value, (received: 4, sent: 2));
    expect(amp.error, isNull);
  });

  testWidgets('duplicate echoes cannot erase a late low-bit correction', (
    tester,
  ) async {
    await start(173);
    amp.edit(29, 67);
    await tester.pump(_echoAt);
    input([0xb0, 29, 67]);
    input([0xb0, 29, 67]);
    expect(amp.rawValues[29], 135);
    await tester.pump(const Duration(seconds: 2));
    report(134);
    expect(amp.values[29], 67);
    expect(amp.rawValues[29], 134);
    input([0xb0, 29, 67]);
    expect(amp.rawValues[29], 134);
    report(173);
    expect(amp.rawValues[29], 173);
    await tester.pump();
    expectOnlyEdit(67);
  });

  testWidgets('every native Reverb step survives matching CC feedback', (
    tester,
  ) async {
    await start(0);
    for (var raw = 0; raw < 256; raw++) {
      report(raw);
      input([0xb0, 29, raw >> 1]);
      expect(amp.rawValues[29], raw);
      expect(amp.values[29], raw >> 1);
      expect(amp.values[54], raw == 0 ? 0 : 127);
    }
    await tester.pump();
    expect(driver.writes, isEmpty);
    expect(midi.counts.value, (received: 513, sent: 1));
  });

  testWidgets(
    'hotplug between echo and correction revokes Live and retries no edit',
    (tester) async {
      await start(18);
      amp.edit(29, 32);
      await tester.pump(_echoAt);
      input([0xb0, 29, 32]);
      driver.names.remove('A');
      driver.setup.add(null);
      await tester.pump(const Duration(milliseconds: 300));
      expect(midi.connected, isFalse);
      expect(amp.live, isFalse);
      final last = amp.rawValues[29];
      report(65);
      expect(amp.rawValues[29], last);

      driver.names['A'] = 'Interface';
      driver.setup.add(null);
      await tester.pump(const Duration(milliseconds: 300));
      expect(midi.connected, isFalse);
      expect(midi.retryProgress.value?.attempt, 1);
      await tester.pump(const Duration(seconds: 5));
      expect(midi.connected, isTrue);
      expect(amp.live, isFalse);
      panel(27);
      expect(amp.rawValues[29], 27);
      amp.edit(29, 30);
      await tester.pump(const Duration(seconds: 5));
      expectOnlyEdit(32);
    },
  );
}
