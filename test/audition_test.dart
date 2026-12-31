import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/live_controllers.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

void main() {
  test('simulator auditions the APP buffer without recalling a slot', () async {
    final amp = AmpSession()..simulate();
    final app = AmpSession();
    addTearDown(amp.dispose);
    addTearDown(app.dispose);
    final bank = amp.bankDump!;
    amp
      ..edit(30, byCc[30]!.rawFor(2))
      ..editNativeLevel(24, 103)
      ..editNativeLevel(25, 215)
      ..editNativeLevel(56, 191)
      ..edit(9, 127);
    final power = amp.rawValues[30];
    app
      ..edit(31, byCc[31]!.rawFor(1))
      ..edit(30, byCc[30]!.rawFor(0))
      ..editNativeLevel(24, 47)
      ..editNativeLevel(25, 83)
      ..editNativeLevel(56, 235)
      ..editNativeLevel(1, 1)
      ..editNativeLevel(29, 203)
      ..editDelayTime(19)
      ..edit(52, 127)
      ..edit(53, 0)
      ..edit(54, 0);
    final original = app.rawValues;
    expect(original[30], isNot(power));
    for (final global in [true, false]) {
      amp.auditionSimulated(app, globalEq: global);
      final expected = {
        ...original,
        30: power,
        if (global) ...{24: 103, 25: 215},
      };
      expect(amp.rawValues, expected);
      expect(amp.values[54], 0);
      expect(amp.reportedMute, isTrue);
      await amp.refresh();
      await amp.requestConfig();
      expect(amp.rawValues, expected);
      expect(amp.config!.reverbMuted, isTrue);
      expect(amp.config!.delayMuted, isTrue);
      expect(amp.config!.modulationMuted, isFalse);
      expect(amp.values[52], 127);
      expect(amp.values[54], 0);
      expect(amp.values[9], 127);
      expect(amp.slot, 0);
      expect(app.rawValues, original);
    }
    amp.edit(31, byCc[31]!.rawFor(0));
    expect(amp.rawValues[56], 191);
    await amp.requestBank();
    expect(amp.compare(bank), isEmpty);
    amp.disconnect();
    expect(() => amp.auditionSimulated(app, globalEq: false), throwsStateError);
  });

  test(
    'audition requires panel feedback and excludes store and power',
    () async {
      final amp = AmpSession();
      addTearDown(amp.dispose);
      final sim = SimulatedAmp();
      amp.connect((request) async => amp.receive(sim.exchange(request)));
      final controls = <int>[];
      expect(() => amp.enableLive((_) async {}), throwsStateError);
      await expectLater(amp.audition(defaultValues), throwsStateError);
      await amp.refresh();
      amp.enableLive((bytes) async {
        expect(bytes.first, 0xb0);
        controls.add(bytes[1]);
        amp.receive(sim.exchange(bytes));
      });
      await amp.requestConfig();
      await amp.requestBank();
      final before = amp.bankDump!;
      await amp.audition({...defaultValues, 56: 74, 31: 84, 30: 124});
      expect(controls.first, 31);
      expect(controls.toSet(), liveControllers);
      expect(controls, isNot(contains(30)));
      expect(amp.values[56], 74);
      await amp.requestBank();
      expect(amp.compare(before), isEmpty);
      controls.clear();
      amp.enableLive((bytes) async {
        controls.add(bytes[1]);
        amp.receive([0xb0, 80, 127]);
      });
      await expectLater(amp.audition(defaultValues), throwsStateError);
      expect(controls, [31]);
      expect(amp.live, false);
    },
  );
}
