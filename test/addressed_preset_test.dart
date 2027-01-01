import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'support/fake_midi_driver.dart';

class _Duplex extends FakeMidiDriver {
  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Adapter',
      canReceive: true,
      canSend: true,
      wired: true,
      connected: opened.contains('A'),
    ),
  ];
}

void main() {
  final record = GmPreset.fromBytes(List.filled(32, 0)..[26] = 101);
  final reply = GmSysex.reportPreset(93, record);
  final panel = GmSysex.reportPreset(93, record, editBuffer: true);
  late AmpSession amp;
  setUp(() => amp = AmpSession());
  tearDown(() => amp.dispose());

  test(
    'a stored reply preserves a Monitor draft, hint and earlier bank',
    () async {
      final model = SimulatedAmp();
      final sent = <List<int>>[];
      amp.connect((bytes) async {
        sent.add(bytes);
        final frame = GmSysex.decode(bytes);
        amp.receive(
          frame.command == 1
              ? model.exchange(bytes)
              : frame.isEditBuffer
              ? panel
              : reply,
        );
      });
      await amp.requestBank();
      await amp.refresh();
      amp.edit(56, 75);
      final bank = amp.rawBank;
      final revision = amp.toneRevision;
      final draft = amp.rawValues;
      expect(amp.panelSlotHint, 93);
      final stored = await amp.requestPreset(93);
      expect(sent.last, GmSysex.requestPreset(93));
      expect(stored.bytes, record.bytes);
      expect(amp.panelSlotHint, 93);
      expect(amp.slotKnown, isFalse);
      expect(amp.hasLocalDraft, isTrue);
      expect(amp.rawValues, draft);
      expect(amp.rawBank, same(bank));
      expect(amp.toneRevision, revision);
    },
  );

  test(
    'matching addressed reply keeps wired identity and Live grant',
    () async {
      final platform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = platform);
      final driver = _Duplex();
      final midi = MidiTransport(driver: driver);
      addTearDown(driver.sources.close);
      addTearDown(driver.setup.close);
      addTearDown(midi.dispose);
      await midi.refresh();
      await midi.connect('A', 'A');
      final sub = midi.messages.listen(amp.receive);
      addTearDown(sub.cancel);
      amp.connect(midi.send);
      driver.onWrite = (bytes) {
        final result = GmIdentity.isRequest(bytes)
            ? [240, 126, 0, 6, 2, 0, 32, 68, 16, 0, 9, 0, 49, 46, 49, 54, 247]
            : GmSysex.decode(bytes).isEditBuffer
            ? panel
            : reply;
        driver.sources.add((id: 'A', bytes: result));
      };
      await amp.refresh();
      await Future<void>.delayed(Duration.zero);
      final identity = midi.verifiedIdentity;
      expect(identity, isNotNull);
      final grant = midi.beginLive(channel: 1);
      amp.enableLive(grant.send, onClose: grant.close);
      driver.writes.clear();
      final stored = await amp.requestPreset(93);
      expect(stored.bytes, record.bytes);
      expect(driver.writes.single.bytes, GmSysex.requestPreset(93));
      expect(midi.verifiedIdentity, same(identity));
      expect(amp.live, isTrue);
      expect(grant.active, isTrue);
      expect(amp.panelCurrent, isTrue);
      expect(amp.slotKnown, isFalse);
      expect(amp.rawBank, isEmpty);
      amp.disableLive();
    },
  );

  test('simulator reads both endpoints without switching slots', () async {
    amp.simulate();
    amp.select(50);
    for (final slot in [0, 127]) {
      expect((await amp.requestPreset(slot)).values, amp.rawBank[slot]);
      expect(amp.slot, 50);
    }
  });

  test(
    'busy or disconnected reads and invalid addresses never dispatch',
    () async {
      await expectLater(amp.requestPreset(1), throwsStateError);
      var calls = 0;
      amp.connect((_) async {
        calls++;
      });
      for (final slot in [-1, 128]) {
        await expectLater(amp.requestPreset(slot), throwsRangeError);
      }
      final first = amp.requestPreset(93);
      await expectLater(amp.requestPreset(93), throwsStateError);
      await expectLater(amp.requestPreset(92), throwsStateError);
      expect(calls, 1);
      amp.receive(reply);
      expect((await first).bytes, record.bytes);
    },
  );

  test(
    'a new route or failed handoff rejects even a synchronous reply',
    () async {
      final handoff = Completer<void>();
      amp.connect((_) async {
        amp.receive(reply);
        await handoff.future;
      });
      final first = amp.requestPreset(93);
      amp.connect((_) async {
        amp.receive(reply);
        throw StateError('handoff failed');
      });
      await expectLater(first, throwsStateError);
      handoff.complete();
      await expectLater(amp.requestPreset(93), throwsStateError);
      expect(amp.busy, isFalse);
    },
  );

  test('wrong slot, panel, bad checksum and duplicate reports cannot resolve a comparison', () async {
    for (final responses in [
      [GmSysex.reportPreset(92, record)],
      [panel],
      [reply.toList()..[23] ^= 1],
      [reply, reply],
    ]) {
      amp.connect((_) async => responses.forEach(amp.receive));
      await expectLater(amp.requestPreset(93), throwsStateError);
      expect(amp.panelCurrent, isFalse);
      expect(amp.rawBank, isEmpty);
      expect(amp.slotKnown, isFalse);
    }
  });

  testWidgets('an echoed query is ignored until timeout', (tester) async {
    amp.connect((bytes) async => amp.receive(bytes));
    final done = expectLater(amp.requestPreset(93), throwsStateError);
    await tester.pump(const Duration(seconds: 9));
    await done;
    expect(amp.error, contains('Timed out'));
    expect(amp.busy, isFalse);
  });
}
