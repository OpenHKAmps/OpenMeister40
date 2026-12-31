import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'support/fake_midi_driver.dart';

/// No MIDI transport, native driver, socket, or device. The synthetic return
/// path is separate from the callback receiving the proposed write.
void main() {
  late AmpSession amp;
  late SimulatedAmp model;
  late List<List<int>> reads;
  late List<List<int>> writes;
  late List<int> config;

  Future<void> read(List<int> message) async {
    expect(GmSysex.isReadRequest(message), isTrue);
    reads.add(message);
    if (GmSysex.decode(message).command == 0x10) {
      amp.receive(GmSysex.reportConfig(config));
    } else {
      amp.receive(model.exchange(message));
    }
  }

  Future<void> record(List<int> message) async => writes.add(message);

  setUp(() async {
    reads = [];
    writes = [];
    config = [16, 0, 32, 1];
    model = SimulatedAmp();
    amp = AmpSession(timeout: const Duration(milliseconds: 200));
    amp.connect(read);
    await amp.refresh();
    reads.clear();
  });
  tearDown(() => amp.dispose());

  test(
    'single-use recall awaits an actual matching slot, never the PC echo',
    () async {
      amp.channel = 16;
      final action = amp.prepareRecall(127);
      expect(action.message, [0xcf, 127]);
      expect(() => action.message[1] = 0, throwsUnsupportedError);
      expect(reads, isEmpty);
      expect(writes, isEmpty);
      await action.execute((bytes) async {
        await record(bytes);
        amp.receive(bytes);
        expect(amp.busy, isTrue);
        expect(amp.panelCurrent, isFalse);
        amp.receive(model.exchange(bytes));
      });
      expect(amp.slot, 127);
      expect(amp.rawValues[56], 255);
      expect(amp.panelCurrent, isTrue);
      expect(amp.busy, isFalse);
      await expectLater(action.execute(record), throwsStateError);
      expect(writes, [
        [0xcf, 127],
      ]);
    },
  );

  test(
    'recall ignores an edit buffer address, rejects wrong stored slot',
    () async {
      final action = amp.prepareRecall(5);
      await expectLater(
        action.execute((bytes) async {
          await record(bytes);
          amp.receive(model.exchange(GmSysex.requestEditBuffer()));
          amp.receive(model.exchange(GmSysex.requestPreset(4)));
        }),
        throwsStateError,
      );
      expect(amp.error, contains('unverified'));
      expect(amp.panelCurrent, isFalse);
      expect(writes, [
        [0xc0, 5],
      ]);
    },
  );

  test('PC echo without a slot report expires with no retry', () async {
    await expectLater(
      amp.prepareRecall(0).execute((bytes) async {
        await record(bytes);
        amp.receive(bytes);
      }),
      throwsA(isA<TimeoutException>()),
    );
    expect(writes, hasLength(1));
    expect(amp.panelCurrent, isFalse);
    expect(amp.busy, isFalse);
  });

  test('each soak step requires an exact edit-buffer readback', () async {
    expect(() => amp.prepareSoak(127), throwsArgumentError);
    for (final step in [124, 93, 62, 31, 0]) {
      await amp.prepareSoak(step).execute((bytes) async {
        await record(bytes);
        model.exchange(bytes);
      });
      expect(writes.last, [0xb0, 30, step]);
      expect(reads.last, GmSysex.requestEditBuffer());
      expect(amp.rawValues[30], step);
    }
    await expectLater(amp.prepareSoak(124).execute(record), throwsStateError);
    expect(amp.rawValues[30], 0);
    expect(amp.panelCurrent, isFalse);
  });

  test('mute and unmute require configuration feedback', () async {
    for (final muted in [true, false]) {
      await amp.prepareMute(muted).execute((bytes) async {
        await record(bytes);
        config[1] = muted ? 1 : 0;
      });
      expect(writes.last, [0xb0, 9, muted ? 127 : 0]);
      expect(reads.last, GmSysex.requestConfig());
      expect(amp.config?.globalMute, muted);
      expect(amp.values[9], muted ? 127 : 0);
    }
    await expectLater(amp.prepareMute(true).execute(record), throwsStateError);
    expect(amp.config?.globalMute, isFalse);
    expect(amp.panelCurrent, isFalse);
  });

  test(
    'configuration preserves mutes, updates local route after matched read',
    () async {
      expect(() => amp.prepareSettings(globalEq: true), throwsStateError);
      config[1] = 9;
      await amp.requestConfig();
      expect(() => amp.prepareSettings(globalEq: false), throwsStateError);
      final action = amp.prepareSettings(
        globalEq: true,
        globalSoak: false,
        midiChannel: 13,
        omni: false,
      );
      expect(GmSysex.decode(action.message).payload, [12, 9, 4, 0]);
      await action.execute((bytes) async {
        await record(bytes);
        expect(amp.channel, 1);
        config = [12, 9, 4, 3];
      });
      expect(amp.channel, 13);
      expect(amp.omni, isFalse);
      expect(amp.config?.globalEq, isTrue);
      expect(amp.config?.globalSoak, isFalse);
      expect(amp.config?.globalMute, isTrue);
      final mismatch = amp.prepareSettings(midiChannel: 7);
      await expectLater(mismatch.execute(record), throwsStateError);
      expect(amp.channel, 13);
      expect(amp.panelCurrent, isFalse);
    },
  );

  test(
    'unknown layouts, compact setup and changed baselines block settings',
    () async {
      for (final payload in [
        [0, 0],
        [0, 0, 64, 1],
      ]) {
        amp.receive(GmSysex.reportConfig(payload));
        expect(() => amp.prepareSettings(globalEq: true), throwsStateError);
      }
      await amp.requestConfig();
      final action = amp.prepareSettings(globalEq: true);
      amp.receive(GmSysex.reportConfig([16, 2, 32, 1]));
      await expectLater(action.execute(record), throwsStateError);
      expect(writes, isEmpty);
    },
  );

  test('stale confirmation rejected after changed values, STORE or route replacement', () async {
    for (final mutate in <void Function()>[
      () => amp.edit(22, 75),
      () => amp.receive(GmSysex.reportParameter(56, 200)),
      () => amp.select(0),
      () => amp.receive([0xb0, 80, 127]),
      () => amp.connect(read),
    ]) {
      final action = amp.prepareRecall(4);
      mutate();
      if (amp.storeArmed) {
        expect(() => amp.prepareRecall(4), throwsStateError);
        amp.receive([0xb0, 80, 0]);
      }
      await expectLater(action.execute(record), throwsStateError);
      await amp.refresh();
    }
    expect(writes, isEmpty);
  });

  test(
    'disconnection during a write cannot read or mutate the replacement',
    () async {
      final gate = Completer<void>();
      final action = amp.prepareMute(true);
      final pending = action.execute((message) => gate.future);
      expect(amp.busy, isTrue);
      expect(() => amp.prepareMute(false), throwsStateError);
      final generation = amp.routeGeneration;
      amp.connect(read);
      expect(amp.routeGeneration, isNot(generation));
      gate.complete();
      await expectLater(pending, throwsStateError);
      expect(reads, isEmpty);
      expect(amp.panelCurrent, isFalse);
      expect(amp.error, isNull);
    },
  );

  test(
    'bank replacement validates atomically and invalidates only the panel',
    () async {
      final complete = model.exchange(GmSysex.requestBank());
      amp.applyVerifiedBank(complete);
      expect(amp.panelCurrent, isFalse);
      expect(amp.bankDump, complete);
      expect(
        () => amp.applyVerifiedBank(complete.toList()..[77] ^= 1),
        throwsFormatException,
      );
      expect(amp.bankDump, complete);
      await amp.refresh();
      amp.invalidatePanel();
      expect(amp.panelCurrent, isFalse);
      expect(amp.bankDump, complete);
      amp.invalidatePanel(invalidateBank: true);
      expect(amp.bankDump, isNull);
    },
  );

  test(
    'guarded transport delivers only confirmed messages and readback queries',
    () async {
      final driver = FakeMidiDriver();
      final transport = MidiTransport.rehearsal(driver: driver);
      final listener = transport.messages.listen(amp.receive);
      addTearDown(() async {
        await listener.cancel();
        transport.dispose();
        await driver.sources.close();
        await driver.setup.close();
      });
      await transport.refresh();
      await transport.connect('A', 'A');
      amp.connect(transport.send);
      driver.onWrite = (bytes) {
        List<int>? response;
        if (bytes.first == 0xf0 && GmSysex.decode(bytes).command == 0x10) {
          response = GmSysex.reportConfig(config);
        } else if (bytes.first == 0xf0 &&
            GmSysex.decode(bytes).command == 0x50) {
          // Status is report-only. The command's zero placeholder does
          // not mean the speaker cable was removed.
          config = [...GmSysex.decode(bytes).payload.take(3), config[3]];
        } else if (bytes.first == 0xb0 && bytes[1] == 9) {
          config[1] = bytes.last == 127 ? 1 : 0;
        } else {
          response = model.exchange(bytes);
        }
        if (response != null) driver.sources.add((id: 'A', bytes: response));
      };
      await amp.refresh();
      Future<void> approve(PhysicalOperation operation) async {
        final plan = transport.prepareWrite([operation.message]);
        final permit = plan.authorize();
        try {
          await operation.execute(permit.send, isCurrent: () => permit.active);
        } finally {
          permit.close();
        }
      }

      await approve(amp.prepareRecall(36));
      await approve(amp.prepareMute(true));
      await approve(amp.prepareSoak(93));
      await approve(amp.prepareSettings(globalEq: true));
      expect(amp.config?.globalEq, true);
      expect(amp.rawValues[30], 93);
      expect(amp.slot, 36);
      expect(driver.writes.map((m) => m.bytes), [
        GmSysex.requestEditBuffer(),
        [0xc0, 36],
        [0xb0, 9, 127],
        GmSysex.requestConfig(),
        [0xb0, 30, 93],
        GmSysex.requestEditBuffer(),
        GmSysex.requestConfig(),
        GmSysex.configFrame([16, 1, 36, 0], fromAmp: false),
        GmSysex.requestConfig(),
      ]);
    },
  );
}
