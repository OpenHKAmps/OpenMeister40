import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

void main() {
  late AmpSession amp;
  late SimulatedAmp model;
  late List<List<int>> sent;
  late int failures;

  Future<void> reply(List<int> request) async {
    sent.add(request);
    amp.receive(model.exchange(request));
  }

  setUp(() async {
    failures = 0;
    amp = AmpSession(onPanelReadFailure: () => failures++);
    model = SimulatedAmp();
    sent = [];
    amp.connect(reply);
    await amp.refresh();
    sent.clear();
  });
  tearDown(() => amp.dispose());

  test(
    'same pair keeps monitor tone, bypass and undo, never route evidence',
    () async {
      amp.receive(GmSysex.reportParameter(56, 37));
      amp.receive([0xb0, 7, 4]);
      amp.receive([0xb0, 20, 8]);
      amp.edit(29, 106);
      amp.edit(54, 0);
      final draft = amp.rawValues;
      final oldPlan = amp.toneRevert!;
      amp.disconnect(preserveDraft: true);
      expect(amp.hasLocalDraft, isTrue);
      amp.connect(reply, preserveDraft: true);
      expect(amp.recoveredDraft, isTrue);
      expect(amp.panelCurrent, isFalse);
      expect(amp.slotKnown, isFalse);
      expect(amp.config, isNull);
      expect(amp.reportedMute, isNull);
      expect(amp.pedalInput(7), isNull);
      expect(amp.values[7], 127);
      expect(amp.values[20], 127);
      expect(amp.effectIndicatorSource(54), EffectIndicatorSource.draft);
      await expectLater(amp.revertTone(oldPlan), throwsStateError);

      amp.receive(model.exchange(GmSysex.requestEditBuffer()));
      amp.receive(GmSysex.reportParameter(56, 99));
      amp.receive([0xb0, 29, 3]);
      amp.receive([0xc0, 7]);
      await amp.recoverPanel();
      await amp.requestConfig();
      expect(amp.recoveryPanelReceived, isTrue);
      expect(amp.rawValues, draft);
      expect(amp.values[54], 0);
      expect(amp.panelSlotHint, isNull);
      expect(amp.panelCurrent, isFalse);
      expect(() => amp.enableLive(reply), throwsStateError);
      expect(() => amp.prepareMute(true), throwsStateError);
      await amp.revertTone(amp.toneRevert!);
      expect(amp.rawValues[56], 37);
      await amp.revertTone(amp.toneRevert!);
      expect(amp.rawValues, draft);
      expect(sent, [GmSysex.requestEditBuffer(), GmSysex.requestConfig()]);
      expect(failures, 0);

      await amp.refresh();
      expect(amp.panelCurrent, isTrue);
      expect(amp.hasLocalDraft, isFalse);
      expect(amp.rawValues, isNot(draft));
      expect(amp.toneRevert, isNull);
    },
  );

  test(
    'an unedited preview stays selected but its cached bank is discarded',
    () async {
      await amp.requestBank();
      amp.select(73);
      final draft = amp.rawValues;
      amp.markUnreachable();
      expect(amp.bankDump, isNull);
      expect(amp.connected, isTrue);
      await amp.recoverPanel();
      expect(amp.recoveredDraft, isTrue);
      expect(amp.slotKnown, isTrue);
      expect(amp.slot, 73);
      expect(amp.rawValues, draft);
      expect(amp.panelCurrent, isFalse);
      amp.disconnect(preserveDraft: true);
      amp.connect(reply);
      expect(amp.slotKnown, isFalse);
      await amp.recoverPanel();
      expect(amp.panelCurrent, isTrue);
      expect(amp.recoveredDraft, isFalse);
    },
  );

  test(
    'a lost Live grant cannot become an unsent draft or be replayed',
    () async {
      var closed = 0;
      amp.enableLive(reply, onClose: () => closed++);
      amp.edit(56, 23);
      amp.markUnreachable();
      expect(amp.live, isFalse);
      expect(amp.recoveredDraft, isFalse);
      expect(closed, 1);
      expect(amp.panelCurrent, isFalse);
      sent.clear();
      await amp.recoverPanel();
      expect(amp.panelCurrent, isTrue);
      expect(amp.live, isFalse);
      expect(amp.toneRevert, isNull);
      expect(sent, [GmSysex.requestEditBuffer()]);
    },
  );

  test(
    'deadlines, failed handoffs and delayed replies cannot replace edits',
    () async {
      amp.edit(21, 119);
      final draft = amp.rawValues;
      amp.connect((_) async {}, preserveDraft: true);
      await amp.requestConfig(readTimeout: Duration.zero);
      expect(amp.error, contains('Timed out'));
      await amp.recoverPanel(readTimeout: Duration.zero);
      expect(amp.recoveryPanelReceived, isFalse);
      expect(failures, 1);
      amp.receive(model.exchange(GmSysex.requestEditBuffer()));
      expect(amp.rawValues, draft);

      final delivery = Completer<void>();
      amp.connect((request) async {
        amp.receive(model.exchange(request));
        await delivery.future;
      }, preserveDraft: true);
      final pending = amp.refresh();
      expect(amp.rawValues, draft);
      delivery.completeError(StateError('failed handoff'));
      await pending;
      expect(amp.recoveredDraft, isTrue);
      expect(amp.rawValues, draft);
      expect(failures, 2);
    },
  );

  test(
    'an edit during an automatic read wins over a late power-up report',
    () async {
      amp.connect((_) async {});
      final pending = amp.recoverPanel();
      amp.edit(21, 101);
      amp.receive(model.exchange(GmSysex.requestEditBuffer()));
      await pending;
      expect(amp.values[21], 101);
      expect(amp.panelCurrent, isFalse);
      expect(amp.recoveryPanelReceived, isTrue);
      amp.receive([0xb0, 80, 127]);
      expect(amp.storeArmed, isTrue);
    },
  );

  test('a later edit supersedes explicit adoption during handoff', () async {
    final delivery = Completer<void>();
    amp.edit(22, 96);
    amp.connect((request) async {
      amp.receive(model.exchange(request));
      await delivery.future;
    }, preserveDraft: true);
    final pending = amp.refresh();
    amp.edit(22, 38);
    delivery.complete();
    await pending;
    expect(amp.rawValues[22], 76);
    expect(amp.recoveredDraft, isTrue);
    expect(amp.panelCurrent, isFalse);
    expect(failures, 1);
    amp.receive(GmSysex.reportParameter(9, 127));
    expect(amp.reportedMute, isTrue);
    amp.receive([0xb0, 9, 0]);
    expect(amp.reportedMute, isNull);
  });
}
