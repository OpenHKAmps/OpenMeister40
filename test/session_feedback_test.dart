import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

/// Synthetic peer only. No MIDI discovery or platform transport.
void main() {
  late AmpSession amp;
  late SimulatedAmp peer;
  late List<List<int>> reads;
  late bool holdSettings;

  setUp(() async {
    peer = SimulatedAmp();
    amp = AmpSession(canReadEffectStatus: () => true);
    reads = [];
    holdSettings = false;
    amp.connect((message) async {
      reads.add(message);
      if (holdSettings && GmSysex.decode(message).command == 0x10) return;
      amp.receive(peer.exchange(message));
    });
    await amp.refresh();
    reads.clear();
  });
  tearDown(() => amp.dispose());

  test('an unsolicited panel retains Monitor bypass only until Live', () {
    amp.receive([0xb0, 54, 127]);
    amp.edit(54, 0);
    amp.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...amp.rawValues, 29: 127}),
        editBuffer: true,
      ),
    );
    expect(amp.values[54], 0);
    expect(amp.hasLocalDraft, isTrue);
    amp.enableLive((_) async => fail('Unexpected write'));
    expect(amp.values[54], 127);
    expect(amp.rawValues[29], 127);
  });

  test(
    'a manual panel read discards only unsent Monitor bypass edits',
    () async {
      amp.receive([0xb0, 54, 127]);
      amp.edit(54, 0);
      expect(amp.values[54], 0);
      await amp.refresh();
      expect(amp.values[54], 127);
      expect(amp.hasLocalDraft, isFalse);
      expect(amp.toneRevert, isNull);

      amp.edit(54, 127);
      amp.receive([0xb0, 54, 0]);
      await amp.refresh();
      expect(amp.values[54], 0);
    },
  );

  test(
    'an explicit report contradicting an established slot is only a hint',
    () async {
      peer.exchange([0xc0, 127]);
      amp.receive([0xc0, 127]);
      await amp.refresh();
      expect(amp.slotKnown, isTrue);
      expect(amp.slot, 127);
      amp.receive([0xb0, 7, 80]);
      amp.receive([0xb0, 54, 0]);
      amp.receive(GmSysex.reportConfig([0, 9, 0, 0]));
      expect(amp.reportedMute, isTrue);
      peer.exchange([0xc0, 1]);
      await amp.refresh();
      expect(amp.values[56], 1);
      expect(amp.panelCurrent, isTrue);
      expect(amp.slotKnown, isFalse);
      expect(amp.panelSlotHint, 1);
      expect(amp.pedalInput(7), isNull);
      expect(amp.reportedMute, isNull);
      expect(amp.config, isNull);
      expect(amp.effectIndicatorSource(54), EffectIndicatorSource.level);
      await amp.refresh();
      expect(amp.slotKnown, isFalse);
    },
  );

  test(
    'stored preview ignores live edits but receives safety and explicit reads',
    () async {
      await amp.requestBank();
      amp.select(21);
      final preview = amp.rawBank[21]!;
      amp.receive(GmSysex.reportParameter(56, 252));
      amp.receive([0xb0, 57, 127]);
      amp.receive(peer.exchange([0xb0, 31, 42]));
      expect(amp.rawValues, preview);
      expect(amp.hasStoreSource, isTrue);
      expect(amp.panelCurrent, isFalse);
      amp.receive([0xb0, 80, 127]);
      expect(amp.storeArmed, isTrue);
      amp.receive([0xb0, 80, 0]);
      amp.receive(GmSysex.reportParameter(9, 127));
      expect(amp.reportedMute, isTrue);
      await amp.refresh();
      expect(amp.panelCurrent, isTrue);
      expect(amp.values[31], 42);
      expect(amp.slotKnown, isFalse);
    },
  );

  test(
    'changing channel preserves the last pedal inputs until a new program',
    () {
      amp.receive([0xb0, 7, 35]);
      amp.receive([0xb0, 20, 98]);
      amp.receive(peer.exchange([0xb0, 31, 42]));
      expect(amp.values[31], 42);
      expect(amp.pedalInput(7), 35);
      expect(amp.pedalInput(20), 98);
      amp.receive([0xc0, 13]);
      expect(amp.pedalInput(7), isNull);
      expect(amp.pedalInput(20), isNull);
    },
  );

  test(
    'jack transitions invalidate panel until a fresh read, including Live',
    () async {
      amp.receive(GmSysex.reportConfig([16, 0, 36, 1]));
      amp.enableLive((_) async => fail('No output expected'));
      amp.receive(GmSysex.reportConfig([0, 0]));
      amp.receive(GmSysex.reportConfig([16, 0, 36, 2]));
      expect(amp.live, isFalse);
      expect(amp.panelCurrent, isFalse);
      amp.receive(GmSysex.reportConfig([16, 0, 36, 3]));
      amp.receive(peer.exchange(GmSysex.requestEditBuffer()));
      expect(amp.panelCurrent, isFalse);
      expect(() => amp.prepareSoak(93, verifyPanel: true), throwsStateError);
      expect(reads, isEmpty);
      await amp.refresh();
      expect(amp.panelCurrent, isTrue);
      expect(amp.live, isFalse);
    },
  );

  for (final after in [31, 24]) {
    test('audition checks Global EQ again after CC$after', () async {
      await amp.requestConfig();
      final sent = <int>[];
      amp.enableLive((message) async {
        sent.add(message[1]);
        amp.receive(peer.exchange(message));
        if (message[1] == after) {
          amp.receive(GmSysex.reportConfig([0, 0, 4, 0]));
        }
      });
      await amp.audition({...amp.values, 24: 117, 25: 111});
      expect(sent, contains(after));
      expect(
        sent.skip(sent.indexOf(after) + 1),
        isNot(contains(anyOf(24, 25))),
      );
    });
  }

  test(
    'no-echo audition supersedes old switches and accepts later status',
    () async {
      for (final cc in [52, 53, 54]) {
        amp.receive(peer.exchange([0xb0, cc, 0]));
      }
      amp.enableLive((message) async {
        final reply = peer.exchange(message);
        if (![52, 53, 54].contains(message[1])) amp.receive(reply);
      });
      await amp.audition({
        ...amp.values,
        1: 80,
        28: 80,
        29: 80,
        52: 127,
        53: 127,
        54: 127,
      });
      await amp.requestConfig();
      expect(
        [
          for (final cc in [52, 53, 54]) amp.values[cc],
        ],
        [127, 127, 127],
      );
      peer.exchange([0xb0, 53, 0]);
      await amp.requestConfig();
      expect(amp.values[53], 0);
    },
  );

  for (final cc in [52, 53, 54]) {
    test(
      'monitor undo restores inferred switch $cc and follows later mute',
      () async {
        amp.receive(GmSysex.reportParameter({52: 1, 53: 28, 54: 29}[cc]!, 80));
        expect(amp.values[cc], 127);
        amp.edit(cc, 0);
        await amp.revertTone(amp.toneRevert!);
        expect(amp.effectIndicatorSource(cc), EffectIndicatorSource.level);
        peer.exchange([0xb0, cc, 0]);
        await amp.requestConfig();
        expect(amp.values[cc], 0);
      },
    );
  }

  testWidgets('overlapping effect sweeps share a read and cancel per switch', (
    tester,
  ) async {
    for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
      amp.receive([0xb0, toggle, 0]);
      // Native 1 projects to CC 0 but is still above the physical minimum.
      amp.receive(GmSysex.reportParameter(level, 1));
      await tester.pump(const Duration(milliseconds: 100));
    }
    amp.receive([0xb0, 53, 0]);
    await tester.pump(const Duration(milliseconds: 149));
    expect(reads, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reads, [GmSysex.requestConfig()]);
    expect(amp.values[52], 127);
    expect(amp.values[53], 0);
    expect(amp.values[54], 127);
    expect(amp.effectIndicatorSource(53), EffectIndicatorSource.switchInput);
  });

  testWidgets('a newer sweep defers only its own in-flight correction', (
    tester,
  ) async {
    holdSettings = true;
    for (final (level, toggle) in [(1, 52), (28, 53)]) {
      amp.receive([0xb0, toggle, 0]);
      amp.receive(GmSysex.reportParameter(level, 71));
    }
    await tester.pump(const Duration(milliseconds: 260));
    expect(reads, [GmSysex.requestConfig()]);
    amp.receive(GmSysex.reportParameter(1, 90));
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, hasLength(1));
    amp.receive(GmSysex.reportConfig([0, 0, 0, 0]));
    expect(amp.values[52], 0);
    expect(amp.values[53], 127);
    holdSettings = false;
    await tester.pump();
    expect(reads, [GmSysex.requestConfig(), GmSysex.requestConfig()]);
    expect(amp.values[52], 127);
  });

  testWidgets('ordinary level CCs never trigger bypass correction', (
    tester,
  ) async {
    for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
      amp.receive([0xb0, toggle, 0]);
      amp.receive([0xb0, level, 69]);
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, isEmpty);
    for (final cc in [52, 53, 54]) {
      expect(amp.values[cc], 0);
      expect(amp.effectIndicatorSource(cc), EffectIndicatorSource.switchInput);
    }
  });

  testWidgets('STORE and local Monitor drafts protect all effect switches', (
    tester,
  ) async {
    amp.receive([0xb0, 52, 0]);
    amp.receive(GmSysex.reportParameter(1, 72));
    amp.receive([0xb0, 80, 127]);
    amp.receive([0xb0, 80, 0]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, isEmpty);
    amp.edit(53, 0);
    amp.receive(GmSysex.reportParameter(28, 65));
    await tester.pump(const Duration(milliseconds: 300));
    expect(amp.values[53], 0);
    expect(amp.hasLocalDraft, isTrue);
    expect(reads, isEmpty);
  });

  for (final duringPoll in [true, false]) {
    testWidgets('Reverb sweep waits for pending settings, poll=$duringPoll', (
      tester,
    ) async {
      holdSettings = true;
      amp.receive([0xb0, 54, 63]);
      if (duringPoll) {
        unawaited(amp.requestConfig());
      } else {
        amp.receive(GmSysex.reportParameter(29, 78));
        await tester.pump(const Duration(milliseconds: 260));
      }
      expect(amp.readingSettings, isTrue);
      amp.receive(GmSysex.reportParameter(29, 90));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reads, [GmSysex.requestConfig()]);
      holdSettings = false;
      amp.receive(GmSysex.reportConfig([0, 8, 0, 0]));
      await tester.pump();
      expect(reads, [GmSysex.requestConfig(), GmSysex.requestConfig()]);
      expect(amp.values[54], 127);
    });
  }
}
