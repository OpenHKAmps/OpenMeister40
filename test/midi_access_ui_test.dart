import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/ui/connection.dart';
import 'package:openmeister40/ui/connection_bar.dart';

/// Leave a stale port in the snapshot to verify the picker gates it on access.
class _Transport extends MidiTransport {
  _Transport(this.issue);
  MidiAccessIssue? issue;
  int scans = 0;

  @override
  MidiAccessIssue? get accessIssue => issue;

  @override
  String? get error => issue == null ? null : 'Raw plugin failure';

  @override
  List<MidiPort> get ports => const [
    MidiPort('a', 'Fixture', canReceive: true, canSend: true),
  ];

  @override
  Future<void> refresh() async {
    scans++;
    issue = null;
    notifyListeners();
  }
}

Future<_Transport> _showBar(
  WidgetTester tester,
  MidiAccessIssue issue, {
  bool compact = false,
  bool simulate = false,
}) async {
  await tester.binding.setSurfaceSize(Size(compact ? 320 : 1024, 650));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final midi = _Transport(issue);
  final amp = AmpSession();
  addTearDown(midi.dispose);
  addTearDown(amp.dispose);
  if (simulate) amp.simulate();
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(compact ? 2 : 1)),
        child: ListenableBuilder(
          listenable: midi,
          builder: (context, _) => Scaffold(
            appBar: ConnectionBar(
              midi: midi,
              amp: amp,
              finding: false,
              onConnect: midi.refresh,
              onRetry: () => fail('A browser retry must not read the amp'),
            ),
          ),
        ),
      ),
    ),
  );
  return midi;
}

void main() {
  testWidgets('unsupported MIDI offers offline help without a request', (
    tester,
  ) async {
    final midi = await _showBar(tester, MidiAccessIssue.unsupported);
    expect(find.text('Web MIDI unavailable'), findsOneWidget);
    expect(find.text('Connect amp'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Learn more'));
    await tester.pumpAndSettle();
    expect(find.text('Connecting your amp'), findsOneWidget);
    expect(find.textContaining('SysEx'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(midi.scans, 0);
  });

  for (final compact in [false, true]) {
    testWidgets('blocked MIDI help and retry (compact: $compact)', (
      tester,
    ) async {
      final midi = await _showBar(
        tester,
        MidiAccessIssue.denied,
        compact: compact,
      );
      expect(find.text('MIDI access blocked'), findsOneWidget);
      expect(find.text('Connect amp'), findsNothing);
      await tester.tap(
        compact ? find.byTooltip('How to allow') : find.text('How to allow'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Allow MIDI access'), findsOneWidget);
      expect(find.textContaining('SysEx'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(midi.scans, 0);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(midi.scans, 1);
      expect(find.text('Connect amp'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('temporary MIDI errors avoid incorrect permission advice', (
    tester,
  ) async {
    final midi = await _showBar(tester, MidiAccessIssue.unavailable);
    expect(find.text('Couldn’t start MIDI'), findsOneWidget);
    expect(find.text('How to allow'), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(midi.scans, 1);
  });

  testWidgets('the running simulator keeps its own status', (tester) async {
    await _showBar(tester, MidiAccessIssue.unsupported, simulate: true);
    expect(find.text('Simulator'), findsOneWidget);
    expect(find.text('MIDI settings'), findsOneWidget);
    expect(find.text('Web MIDI unavailable'), findsNothing);
  });

  for (final issue in [MidiAccessIssue.denied, MidiAccessIssue.unsupported]) {
    testWidgets(
      'MIDI picker hides stale ports and preserves simulator access for $issue',
      (tester) async {
        final midi = _Transport(issue);
        addTearDown(midi.dispose);
        var simulations = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AlertDialog(
                scrollable: true,
                content: ConnectionPanel(
                  transport: midi,
                  onSimulate: () => simulations++,
                  onDisconnect: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final denied = issue == MidiAccessIssue.denied;
        expect(find.text('Raw plugin failure'), findsNothing);
        expect(find.text('Find MIDI devices'), findsNothing);
        expect(find.text('Connect MIDI'), findsNothing);
        expect(find.text('Simulator'), findsNothing);
        const sim = [
          LogicalKeyboardKey.keyS,
          LogicalKeyboardKey.keyI,
          LogicalKeyboardKey.keyM,
        ];
        for (final key in [...sim, ...sim, LogicalKeyboardKey.enter]) {
          await tester.sendKeyEvent(key);
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('Simulator'));
        expect(simulations, 1);
        await tester.tap(find.text(denied ? 'How to allow' : 'Learn more'));
        await tester.pumpAndSettle();
        expect(find.textContaining('SysEx'), findsOneWidget);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        expect(midi.scans, 0);
        if (denied) {
          await tester.tap(find.text('Retry'));
          await tester.pumpAndSettle();
          expect(midi.scans, 1);
          expect(find.text('Connect MIDI'), findsOneWidget);
        } else {
          expect(find.text('Retry'), findsNothing);
        }
      },
    );
  }
}
