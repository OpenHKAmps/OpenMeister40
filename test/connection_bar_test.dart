import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/ui/connection_bar.dart';

void main() {
  testWidgets('Status stays in the bar at 200% text on a narrow phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final midi = MidiTransport();
    final amp = AmpSession();
    addTearDown(midi.dispose);
    addTearDown(amp.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            appBar: ConnectionBar(
              midi: midi,
              amp: amp,
              finding: false,
              onConnect: () {},
              onRetry: null,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final bar = tester.getRect(find.byType(ConnectionBar));
    expect(bar.height, greaterThan(62));
    expect(
      bar.bottom,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.textContaining('Edit presets offline')).dy,
      ),
    );
  });

  for (final width in [320.0, 360.0, 719.0, 720.0, 1200.0]) {
    testWidgets('Connect and retry are visible at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final midi = MidiTransport();
      final amp = AmpSession();
      addTearDown(midi.dispose);
      addTearDown(amp.dispose);
      var connects = 0;
      var retries = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: amp,
            builder: (context, _) => Scaffold(
              appBar: ConnectionBar(
                midi: midi,
                amp: amp,
                finding: false,
                onConnect: () => connects++,
                onRetry: () => retries++,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Amp offline'), findsOneWidget);
      expect(
        find.bySemanticsLabel('OpenMeister Deluxe 40'),
        width >= 720 ? findsOneWidget : findsNothing,
      );
      expect(tester.getCenter(find.text('Connect amp')).dy, lessThan(72));
      await tester.tap(find.text('Connect amp'));
      expect(connects, 1);
      amp.connect((_) async {});
      final read = amp.refresh();
      await tester.pump();
      expect(find.text('Waiting for amp…'), findsOneWidget);
      await tester.pump(amp.timeout);
      await read;
      await tester.pump();
      expect(find.text('No amp reply'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      expect(retries, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
