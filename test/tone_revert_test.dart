import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/protocol/sysex.dart';

void main() {
  late AmpSession session;
  setUp(() => session = AmpSession());
  tearDown(() => session.dispose());

  for (final simulated in [false, true]) {
    test(
      'type-only Undo and Redo retain all 64 rates (simulator $simulated)',
      () async {
        if (simulated) session.simulate();
        final base = session.rawValues;
        for (var code = 0; code <= 255; code++) {
          final rate = code % 64;
          final nextType = (code ~/ 64 + 1) % 4;
          session.loadRaw({...base, 12: code});
          session.edit(26, modulationRateControl(rate) ^ 1);
          expect(session.toneRevert, isNull);
          session.edit(12, nextType * 32);
          expect(session.rawValues[12], nextType * 64 + rate);
          expect(session.toneRevert!.controls, [12]);
          await session.revertTone(session.toneRevert!);
          expect(session.rawValues[12], code);
          session.edit(26, modulationRateControl(rate) ^ 1);
          expect(session.toneRevert!.redo, isTrue);
          expect(session.toneRevert!.controls, [12]);
          await session.revertTone(session.toneRevert!);
          expect(session.rawValues[12], nextType * 64 + rate);
          expect(session.values[26], modulationRateControl(rate));
        }
      },
    );
  }

  test('rate preview uses the native six-bit scale for every step', () {
    final base = session.rawValues;
    for (var rate = 0; rate <= 63; rate++) {
      final previous = 63 - rate;
      session.loadRaw({...base, 12: 128 + previous});
      session.edit(26, modulationRateControl(rate));
      expect(session.toneRevert!.controls, [26]);
      expect(
        session.toneRevert!.preview,
        'Mod speed  ${(100 * rate / 63).round()}% → ${(100 * previous / 63).round()}%',
      );
    }
  });

  test(
    'APP round trip restores low bits, type, rate and effect switches',
    () async {
      session.loadRaw({...session.rawValues, 56: 31, 12: 87});
      final before = session.rawValues;
      final controls = session.values;
      session.edit(56, 86);
      session.edit(12, 96);
      session.edit(26, 22);
      session.edit(54, 0);
      final after = session.rawValues;
      final edited = session.values;
      final plan = session.toneRevert!;
      expect(plan.preview, contains('Reverb  Off → On'));
      expect(plan.preview, contains('Modulation type  Tremolo → Flanger'));
      await session.revertTone(plan);
      expect(session.values, controls);
      expect(session.rawValues, before);
      expect(session.toneRevert!.redo, isTrue);
      await session.revertTone(session.toneRevert!);
      expect(session.rawValues, after);
      expect(session.values, edited);
      await session.revertTone(session.toneRevert!);
      session.edit(21, 5);
      expect(session.toneRevert!.redo, isFalse);
      expect(session.toneRevert!.controls, [21]);
      session.select(3);
      expect(session.toneRevert, isNull);
    },
  );

  test(
    'simulator changes channel without storing a preset or toggling mute',
    () async {
      session.simulate();
      final saved = session.bankDump;
      final before = session.rawValues;
      session.edit(31, 84);
      session.edit(56, 90);
      session.edit(9, 127);
      await session.revertTone(session.toneRevert!);
      expect(session.rawValues, before);
      expect(session.bankDump, saved);
      expect(session.reportedMute, isTrue);
      await session.revertTone(session.toneRevert!);
      expect(session.values[31], 84);
      expect(session.values[56], 90);
    },
  );

  test('monitor stays local and stale previews cannot be replayed', () async {
    session.connect((_) async => fail('Unexpected output'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues(session.rawValues),
        editBuffer: true,
      ),
    );
    final before = session.rawValues;
    session.edit(56, 7);
    final old = session.toneRevert!;
    session.edit(57, 7);
    await expectLater(session.revertTone(old), throwsStateError);
    await session.revertTone(session.toneRevert!);
    expect(session.rawValues, before);
    expect(session.panelCurrent, isTrue);
  });

  for (final liveFirst in [false, true]) {
    test(
      'Revert respects later knob input with Live initially $liveFirst',
      () async {
        session.connect((_) async => fail('Unexpected output'));
        session.receive(
          GmSysex.reportPreset(
            0,
            GmPreset.fromValues({...session.rawValues, 21: 40, 29: 30}),
            editBuffer: true,
          ),
        );
        final sent = <List<int>>[];
        void enable() => session.enableLive((bytes) async => sent.add(bytes));
        if (liveFirst) enable();
        session.edit(21, 42);
        session.receive(GmSysex.reportParameter(29, 76));
        if (!liveFirst) enable();
        session.edit(29, 81);
        session.receive(GmSysex.reportParameter(29, 162));
        sent.clear();
        await session.revertTone(session.toneRevert!);
        expect(sent, [
          if (liveFirst) [0xb0, 21, 20],
          [0xb0, 29, 38],
        ]);
      },
    );
  }

  test('a monitor value never becomes a physical undo target', () async {
    session.connect((_) async => fail('Unexpected output'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...session.rawValues, 21: 40}),
        editBuffer: true,
      ),
    );
    final sent = <List<int>>[];
    session.edit(21, 42);
    session.enableLive((bytes) async => sent.add(bytes));
    session.edit(21, 70);
    await session.revertTone(session.toneRevert!);
    expect(sent.last, [0xb0, 21, 20]);
  });

  test(
    'Live discards unsent channel, volume and speed before any write',
    () async {
      session.connect((_) async => fail('Unexpected query'));
      session.receive(
        GmSysex.reportPreset(
          0,
          GmPreset.fromValues({...session.rawValues, 31: 0, 57: 40, 12: 16}),
          editBuffer: true,
        ),
      );
      final messages = <List<int>>[];
      void enable() => session.enableLive((bytes) async => messages.add(bytes));
      session.edit(57, 127);
      session.edit(26, 127);
      session.edit(31, 42);
      enable();
      expect(session.values[31], 0);
      expect(session.values[57], 20);
      expect(session.values[26], 32);
      expect(messages, isEmpty);
      session.disableLive();
      enable();
      session.edit(57, 60);
      session.edit(12, 96);
      await session.revertTone(session.toneRevert!);
      expect(messages.where((m) => m[1] == 57).map((m) => m[2]), [60, 20]);
      expect(messages.last, [0xb0, 12, 8]);
      expect(messages.where((m) => m[1] == 26), isEmpty);
      expect(messages.where((m) => m[1] == 31), isEmpty);
    },
  );

  test('a channel revert keeps a later global Presence report', () async {
    session.connect((_) async => fail('Unexpected query'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...session.rawValues, 25: 80, 31: 0}),
        editBuffer: true,
      ),
    );
    session.receive(GmSysex.reportConfig([0, 0, 4, 0]));
    final messages = <List<int>>[];
    session.enableLive((bytes) async => messages.add(bytes));
    session.edit(31, 42);
    session.receive(GmSysex.reportParameter(25, 120));
    await session.revertTone(session.toneRevert!);
    expect(session.rawValues[25], 120);
    expect(messages.map((m) => m[1]), [31, 31]);
  });

  test(
    'returning to a channel restores edits cached before leaving it',
    () async {
      final peer = SimulatedAmp();
      peer.exchange([0xb0, 56, 36]);
      Future<void> exchange(List<int> bytes) async {
        session.receive(peer.exchange(bytes));
      }

      session.connect(exchange);
      await session.refresh();
      session.enableLive(exchange);
      session.edit(56, 90);
      session.edit(31, 42);
      expect(session.values[56], 36);
      final plan = session.toneRevert!;
      expect(plan.controls, contains(56));
      await session.revertTone(plan);
      expect(session.values[31], 0);
      expect(session.values[56], 36);
      await session.refresh();
      expect(session.values[56], 36);
    },
  );

  test(
    'external rate and delay update only their part of the undo target',
    () async {
      session.connect((_) async => fail('Unexpected output'));
      session.receive(
        GmSysex.reportPreset(
          0,
          GmPreset.fromValues({...session.rawValues, 12: 67, 4: 44}),
          editBuffer: true,
        ),
      );
      session.edit(12, 96);
      session.receive([0xb0, 26, 44]);
      session.receive([0xb0, 4, 77]);
      session.receive([0xb0, 36, 64]);
      session.edit(26, 10);
      session.edit(4, 19);
      await session.revertTone(session.toneRevert!);
      expect(session.rawValues[12], 64 | 22);
      expect(session.values[26], 44);
      expect(session.rawValues[4], 155);
    },
  );

  test('type-only Revert retains an independent speed input', () async {
    session.connect((_) async => fail('Unexpected output'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...session.rawValues, 12: 16}),
        editBuffer: true,
      ),
    );
    final sent = <List<int>>[];
    session.edit(26, 33);
    expect(session.hasLocalDraft, isFalse);
    session.enableLive((bytes) async => sent.add(bytes));
    session.edit(26, 33);
    expect(session.toneRevert, isNull);
    session.edit(12, 96);
    session.receive([0xb0, 12, 104]);
    final plan = session.toneRevert!;
    session.receive([0xb0, 26, 44]);
    await expectLater(session.revertTone(plan), throwsStateError);
    await session.revertTone(session.toneRevert!);
    expect(sent, [
      [0xb0, 26, 33],
      [0xb0, 12, 104],
      [0xb0, 12, 11],
    ]);
    expect(session.rawValues[12], 22);
  });

  test(
    'Monitor CC12 inherits the real rate bit, never the local draft bit',
    () {
      session.connect((_) async => fail('Unexpected output'));
      session.receive(
        GmSysex.reportPreset(
          0,
          GmPreset.fromValues({...session.rawValues, 12: 17}),
          editBuffer: true,
        ),
      );
      session.edit(26, 32);
      expect(session.rawValues[12], 16);
      session.receive([0xb0, 12, 104]);
      expect(session.rawValues[12], 209);
      session.enableLive((_) async => fail('Unexpected output'));
      expect(session.rawValues[12], 209);
    },
  );

  test(
    'Live Undo for both modulation controls restores the low rate bit last',
    () async {
      session.connect((_) async => fail('Unexpected query'));
      session.receive(
        GmSysex.reportPreset(
          0,
          GmPreset.fromValues({...session.rawValues, 12: 17}),
          editBuffer: true,
        ),
      );
      final sent = <List<int>>[];
      session.enableLive((bytes) async => sent.add(bytes));
      session.edit(26, 44);
      session.edit(12, 96);
      expect(session.rawValues[12], 214);
      sent.clear();
      await session.revertTone(session.toneRevert!);
      expect(session.rawValues[12], 17);
      expect(sent, [
        [0xb0, 12, 8],
        [0xb0, 26, 34],
      ]);
      sent.clear();
      await session.revertTone(session.toneRevert!);
      expect(session.rawValues[12], 214);
      expect(sent, [
        [0xb0, 12, 107],
        [0xb0, 26, 44],
      ]);
    },
  );

  test(
    'a global EQ change during channel Revert stops the local EQ writes',
    () async {
      session.connect((_) async => fail('Unexpected output'));
      session.receive(
        GmSysex.reportPreset(
          0,
          GmPreset.fromValues({...session.rawValues, 31: 0, 25: 80}),
          editBuffer: true,
        ),
      );
      session.receive(GmSysex.reportConfig([0, 0, 0, 0]));
      final sent = <List<int>>[];
      session.enableLive((bytes) async {
        sent.add(bytes);
        if (bytes[1] == 31 && bytes[2] == 0) {
          session.receive(GmSysex.reportConfig([0, 0, 4, 0]));
        }
      });
      session.edit(31, 42);
      session.receive(GmSysex.reportParameter(25, 120));
      final plan = session.toneRevert!;
      expect(plan.controls, contains(25));
      await expectLater(session.revertTone(plan), throwsStateError);
      expect(sent.map((bytes) => bytes[1]), [31, 31]);
      expect(session.live, isFalse);
      expect(session.panelCurrent, isFalse);
    },
  );

  test('Store interrupts a multi-control revert with no retry', () async {
    session.connect((_) async => fail('Unexpected output'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues(session.rawValues),
        editBuffer: true,
      ),
    );
    final sent = <List<int>>[];
    var interrupt = false;
    session.enableLive((bytes) async {
      sent.add(bytes);
      if (interrupt) session.receive([0xb0, 80, 127]);
    });
    session.edit(21, 8);
    session.edit(29, 55);
    sent.clear();
    interrupt = true;
    await expectLater(
      session.revertTone(session.toneRevert!),
      throwsStateError,
    );
    expect(sent, hasLength(1));
    expect(session.toneRevert, isNull);
    expect(session.live, isFalse);
  });
}
