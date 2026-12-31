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

  Future<MidiLivePermit> start(int raw) async {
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
      controllers: const {29},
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
    amp.disableLive();
    expect(permit.active, isFalse);
    pending.complete();
    await tester.pump();
    expectOnlyEdit(30);
    await expectLater(permit.send([0xb0, 29, 32]), throwsStateError);
    expect(amp.live, isFalse);
    expect(amp.error, isNull);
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
