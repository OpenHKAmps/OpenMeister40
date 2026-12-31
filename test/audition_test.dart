import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/live_controllers.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

void main() {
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
