import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/ui/amp_editor.dart';

void main() {
  testWidgets('Tap pairs stay on one tone and Live sends only delay time', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = AmpSession();
    addTearDown(session.dispose);
    session.connect((_) async => fail('Unexpected device request'));
    session.receive(
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...session.rawValues, 4: 80}),
        editBuffer: true,
      ),
    );
    final sent = <List<int>>[];
    Future<void> show({int slot = 0, bool waiting = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AmpEditor(
            createTapClock: tester.binding.clock.stopwatch,
            hardware: true,
            connected: true,
            libraryName: session.live ? 'AMP • Live' : 'AMP • Monitor',
            slot: slot,
            awaitingPanel: waiting,
            names: List.filled(128, 'Tone'),
            values: session.values,
            rawValues: session.rawValues,
            onChange: session.edit,
            onAction: (_) => fail('Unexpected action'),
            onRename: (_) => fail('Unexpected rename'),
            onSelect: (_) => fail('Unexpected recall'),
          ),
        ),
      );
    }

    Future<void> tapAfter(int milliseconds) async {
      await tester.pump(Duration(milliseconds: milliseconds));
      await tester.tap(find.text('TAP TEMPO'));
    }

    await show();
    await tapAfter(0);
    session.enableLive((bytes) async => sent.add(bytes));
    await show();
    await tapAfter(600);
    await show(slot: 1);
    await tapAfter(600);
    await show(slot: 1, waiting: true);
    await show(slot: 1);
    await tapAfter(600);
    await tapAfter(2000);
    await tapAfter(2100);
    expect(sent, isEmpty);

    // An ordinary rebuild must not interrupt the gesture.
    await show(slot: 1);
    await tapAfter(600);
    await tapAfter(500);
    final first = delayRawForMs(600);
    final delay = delayRawForMs(550);
    expect(sent, [
      [0xb0, 4, first],
      [0xb0, 4, delay],
    ]);
    expect(session.toneRevert!.controls, [4]);
    expect(session.toneRevert!.preview, contains('physical amp'));
    await session.revertTone(session.toneRevert!);
    await session.revertTone(session.toneRevert!);
    expect(sent, [
      [0xb0, 4, first],
      [0xb0, 4, delay],
      [0xb0, 4, 40],
      [0xb0, 4, delay],
    ]);
  });
}
