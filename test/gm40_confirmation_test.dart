import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

/// In-memory confirmation races. Each fixture controls the order of incoming
/// reports independently of when the driver hands off the request.
void main() {
  const baseline = [16, 6, 1, 1]; // Omni, two effect mutes, Learn, status
  const muted = [16, 7, 1, 3];
  const changed = [11, 6, 1, 3]; // Channel 12, Omni off, new status
  late AmpSession amp;
  late SimulatedAmp model;
  late List<List<int>> events;
  late bool current;
  late int reads;
  late void Function(int read) respond;

  void report(List<int> payload) => amp.receive(GmSysex.reportConfig(payload));

  Future<void> execute(PhysicalOperation operation) => operation.execute(
    (message) async => events.add(message),
    isCurrent: () => current,
  );

  setUp(() async {
    model = SimulatedAmp();
    events = [];
    current = true;
    reads = 0;
    amp = AmpSession(timeout: const Duration(milliseconds: 150));
    amp.connect((request) async {
      if (GmSysex.decode(request).command == 0) {
        amp.receive(model.exchange(request));
        return;
      }
      expect(request, GmSysex.requestConfig());
      events.add(request);
      respond(++reads);
    });
    await amp.refresh();
    report(baseline);
  });
  tearDown(() => amp.dispose());

  for (final settings in [false, true]) {
    final name = settings ? 'setup' : 'mute';
    PhysicalOperation prepare() => settings
        ? amp.prepareSettings(midiChannel: 12, omni: false)
        : amp.prepareMute(true);
    final expected = settings ? changed : muted;

    test(
      '$name requires independent preflight and confirmation reports',
      () async {
        respond = (n) {
          if (!settings && n == 2) {
            amp.receive([0xb0, 9, 127]); // normal command echo
            amp.receive(GmSysex.reportParameter(9, 127));
          }
          report(n == 1 ? baseline : expected);
        };
        final action = prepare();
        await execute(action);
        expect(events, [
          GmSysex.requestConfig(),
          action.message,
          GmSysex.requestConfig(),
        ]);
        expect(amp.reportedMute, !settings);
        expect(amp.channel, settings ? 12 : 1);
        expect(amp.error, isNull);
      },
    );

    for (final (label, conflict) in <(String, List<int>)>[
      ('compact', GmSysex.reportConfig([0, 0])),
      ('routing', GmSysex.reportConfig([17, 6, 1, 1])),
      ('effect mute', GmSysex.reportConfig([16, 2, 1, 1])),
      ('MIDI Learn', GmSysex.reportConfig([16, 6, 0, 1])),
      ('global mode', GmSysex.reportConfig([16, 6, 33, 1])),
      ('STORE', [0xb0, 80, 127]),
      ('program', [0xc0, 12]),
      ('controller on another channel', [0xbf, 57, 81]),
      ('native parameter', GmSysex.reportParameter(9, 127)),
    ]) {
      test('$name preflight blocks a transient $label change', () async {
        respond = (_) {
          amp.receive(conflict);
          if (label == 'STORE') amp.receive([0xb0, 80, 0]);
          report(baseline);
        };
        final action = prepare();
        await expectLater(execute(action), throwsStateError);
        expect(events, [GmSysex.requestConfig()]);
        expect(amp.channel, 1);
        await expectLater(execute(action), throwsStateError);
        expect(events, hasLength(1));
      });
    }

    for (final stage in [0, 1, 2]) {
      test('$name rejects revoked permission at step $stage', () async {
        current = stage != 0;
        respond = (n) {
          report(n == 1 ? baseline : expected);
          if (stage == n) current = false;
        };
        final action = prepare();
        await expectLater(execute(action), throwsStateError);
        expect(events, [
          if (stage >= 1) GmSysex.requestConfig(),
          if (stage == 2) ...[action.message, GmSysex.requestConfig()],
        ]);
        expect(amp.channel, 1);
        expect(amp.busy, isFalse);
      });
    }

    test(
      '$name cannot accept a matching reply after conflicting control feedback',
      () async {
        respond = (n) {
          if (n == 1) return report(baseline);
          report(expected);
          amp.receive([0xb0, 9, settings ? 127 : 0]);
          report(expected);
        };
        await expectLater(execute(prepare()), throwsStateError);
        expect(amp.channel, 1);
        expect(amp.panelCurrent, isFalse);
        expect(events, hasLength(3));
      },
    );
  }

  for (final (name, contradiction) in <(String, List<int>)>[
    ('a compact report', GmSysex.reportConfig([0, 1])),
    ('a changed effect flag', GmSysex.reportConfig([16, 3, 1, 3])),
    ('a changed global mode', GmSysex.reportConfig([16, 7, 33, 3])),
    ('an uncertain mute parameter', GmSysex.reportParameter(9, 1)),
    ('an opposite mute parameter', GmSysex.reportParameter(9, 0)),
    ('a volume change', GmSysex.reportParameter(57, 197)),
  ]) {
    test('mute confirmation rejects $name even after a valid report', () async {
      respond = (n) {
        if (n == 1) return report(baseline);
        report(muted);
        amp.receive(contradiction);
      };
      await expectLater(execute(amp.prepareMute(true)), throwsStateError);
      expect(amp.error, contains('unverified'));
      expect(amp.panelCurrent, isFalse);
      expect(events, hasLength(3));
    });
  }

  test(
    'contradiction as the command releases busy state prevents success',
    () async {
      respond = (n) => report(n == 1 ? baseline : muted);
      void conflict() {
        if (reads == 2 && !amp.busy) {
          amp.removeListener(conflict);
          amp.receive([0xb0, 9, 0]);
        }
      }

      amp.addListener(conflict);
      await expectLater(execute(amp.prepareMute(true)), throwsStateError);
      expect(amp.reportedMute, isNull);
      expect(events, hasLength(3));
    },
  );

  test('a compact report cannot prepare mute or setup', () {
    report([0, 0]);
    expect(() => amp.prepareMute(true), throwsStateError);
    expect(() => amp.prepareSettings(omni: true), throwsStateError);
    expect(events, isEmpty);
  });

  test('missing second report cannot reuse the first configuration', () async {
    respond = (n) {
      if (n == 1) report(baseline);
    };
    await expectLater(execute(amp.prepareMute(true)), throwsStateError);
    expect(events, hasLength(3));
    expect(amp.reportedMute, isNull);
    expect(amp.panelCurrent, isFalse);
  });

  test(
    'panel evidence is dropped once for failed and superseded reads',
    () async {
      var failures = 0;
      final session = AmpSession(onPanelReadFailure: () => failures++);
      addTearDown(session.dispose);
      session.connect((bytes) async {
        session.receive(model.exchange(bytes));
        throw StateError('handoff failed');
      });
      await session.refresh();
      expect(failures, 1);
      expect(session.panelCurrent, isFalse);
      session.connect((_) async {});
      final pending = session.refresh();
      session.select(9);
      await pending;
      expect(failures, 2);
      session.receive(model.exchange(GmSysex.requestEditBuffer()));
      expect(session.panelCurrent, isFalse);
      final next = session.refresh();
      session.receive([0xc0, 12]);
      await next;
      expect(failures, 3);
      session.connect((bytes) async => session.receive(model.exchange(bytes)));
      await session.refresh();
      expect(session.panelCurrent, isTrue);
      expect(failures, 3);
    },
  );

  test(
    'old panel read cannot invalidate a disconnected or replaced route',
    () async {
      var failures = 0;
      final session = AmpSession(onPanelReadFailure: () => failures++);
      final release = Completer<void>();
      session.connect((_) => release.future);
      final pending = session.refresh();
      session.disconnect();
      await pending;
      session.connect((bytes) async => session.receive(model.exchange(bytes)));
      await session.refresh();
      release.completeError(StateError('old link'));
      await Future<void>.delayed(Duration.zero);
      expect(session.panelCurrent, isTrue);
      session.connect((_) async {});
      final trailing = session.refresh();
      session.dispose();
      await trailing;
      expect(failures, 0);
    },
  );
}
