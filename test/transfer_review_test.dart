import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/ui/transfer_review.dart';

void main() {
  final silent = GmPreset.fromBytes(List.filled(32, 0));
  final loud = GmPreset.fromValues({...silent.values, 30: 124}, base: silent);
  final bank = List.filled(128, silent);

  Future<void> review(
    WidgetTester tester,
    List<GmPreset> desired, {
    int? slot,
  }) async {
    final plan = TransferPlan(
      before: GmSysex.reportBank(bank),
      target: GmSysex.reportBank(desired),
      slot: slot,
    );
    await tester.binding.setSurfaceSize(const Size(360, 470));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertDialog(
            scrollable: true,
            title: Text(
              slot == null
                  ? 'Restore ${plan.slots.length} AMP slots?'
                  : 'Overwrite AMP slot ${slot + 1}?',
            ),
            content: TransferReview(
              plan: plan,
              label: 'APP • ${'Very long preset name ' * 3}',
              route: 'USB MIDI interface input → USB MIDI interface output',
              onCompare: () {},
            ),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancel')),
              FilledButton(
                onPressed: () {},
                child: Text(slot == null ? 'Restore' : 'Store'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
  }

  testWidgets(
    'One scrollable review covers all 128 changes with pinned actions',
    (tester) async {
      await review(tester, List.filled(128, loud));
      expect(find.text('Replace AMP slots 1–128.'), findsOneWidget);
      expect(find.text('Power Soak changes (128)'), findsOneWidget);
      expect(find.text('Speaker Off → 40 W'), findsNWidgets(128));
      expect(find.text('#1 · 1A'), findsOneWidget);
      final last = find.text('#128 · 32D');
      final action = find.text('Restore').hitTestable();
      final position = tester.getCenter(action);
      expect(last.hitTestable(), findsNothing);
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(tester.getCenter(action), position);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('A single Store never includes unrelated source slots', (
    tester,
  ) async {
    await review(tester, List.filled(128, loud), slot: 1);
    expect(find.text('Replace AMP preset #2 · 1B.'), findsOneWidget);
    expect(find.text('Power Soak changes (1)'), findsOneWidget);
    expect(find.text('Speaker Off → 40 W'), findsOneWidget);
    expect(find.text('#2 · 1B'), findsOneWidget);
    expect(find.text('#1 · 1A'), findsNothing);
    expect(find.text('Store').hitTestable(), findsOneWidget);
  });

  testWidgets('List all affected slots even when only one changes power', (
    tester,
  ) async {
    final edited = GmPreset.fromValues({
      ...silent.values,
      56: 15,
    }, base: silent);
    await review(
      tester,
      bank.toList()
        ..[0] = edited
        ..[1] = loud
        ..[7] = edited
        ..[127] = edited,
    );
    expect(find.text('Replace AMP slots 1–2, 8, 128.'), findsOneWidget);
    expect(find.text('Power Soak changes (1)'), findsOneWidget);
    expect(find.text('#2 · 1B'), findsOneWidget);
    expect(find.text('#8 · 2D'), findsNothing);
    expect(find.text('Speaker Off → 40 W'), findsOneWidget);
  });
}
