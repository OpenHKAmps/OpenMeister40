import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/ui/pedal_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_midi_driver.dart';

void main() {
  test('Omni does not splice delay bytes from different pedal channels', () {
    final amp = AmpSession()
      ..connect((_) async {})
      ..omni = true;
    amp.receive([0xb0, 4, 25]);
    final original = amp.rawValues[4];
    amp.receive([0xbf, 36, 64]);
    expect(amp.rawValues[4], original);
    amp.receive([0xb0, 36, 64]);
    expect(amp.rawValues[4], 51);
    amp.receive([0xb0, 36, 0]);
    expect(amp.rawValues[4], 51);
    amp.dispose();
  });

  test(
    'soft positions are not stored or synthesized as hardware feedback',
    () async {
      final driver = FakeMidiDriver();
      final midi = MidiTransport.rehearsal(driver: driver);
      final amp = AmpSession();
      final model = SimulatedAmp();
      await midi.refresh();
      await midi.connect('A', 'A');
      amp.connect((message) async => amp.receive(model.exchange(message)));
      await amp.refresh();
      expect(() => amp.preparePedal(57, 80), throwsArgumentError);
      expect(() => amp.preparePedal(7, 128), throwsRangeError);
      final before = amp.rawValues;
      for (final cc in [7, 20]) {
        final change = amp.preparePedal(cc, 45);
        expect(change.hasReadback, isFalse);
        expect(amp.pedalInput(cc), isNull);
        await expectLater(midi.sendControl(change.message), throwsStateError);
        final permit = midi.prepareWrite([change.message]).authorize();
        await change.execute(permit.send);
        permit.close();
        expect(driver.writes.last.bytes, [0xb0, cc, 45]);
        expect(amp.pedalInput(cc), isNull);
        amp.receive([0xb0, cc, 22]);
        expect(amp.pedalInput(cc), 22);
        expect(amp.rawValues, before);
      }
      amp.disconnect();
      expect(amp.pedalInput(7), isNull);
      midi.dispose();
      amp.dispose();
    },
  );

  testWidgets(
    'pedal panel on phone drives simulator but stages physical values locally',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final amp = AmpSession()..simulate();
      await tester.pumpWidget(MaterialApp(home: PedalPanel(amp: amp)));
      await tester.tap(find.byType(Slider).first);
      await tester.pumpAndSettle();
      expect(amp.pedalInput(7), isNotNull);
      final sent = <List<int>>[];
      amp.connect((bytes) async => sent.add(bytes));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connection changed'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(
          home: PedalPanel(key: UniqueKey(), amp: amp, allowSend: true),
        ),
      );
      await tester.tap(find.byType(Slider).first);
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(amp.pedalInput(7), isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      amp.dispose();
    },
  );
}
