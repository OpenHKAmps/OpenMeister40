import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/comparison.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/bank_comparison.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Low bits, modulation and reserved bytes remain distinguishable', () {
    final original = GmPreset.fromBytes(List.filled(32, 0));
    final bank = List.filled(128, original);
    final first = GmSysex.reportBank(bank);
    bank[127] = GmPreset.fromBytes(
      original.bytes.toList()
        ..[1] = 1
        ..[25] = 67
        ..[26] = 23
        ..[30] = 65
        ..[31] = 64,
    );
    final comparison = BankComparison.frames(
      first,
      GmSysex.reportBank(bank),
      target: 'Plan',
    );
    final row = comparison.changes.single;
    expect(row.slot, 127);
    expect(
      row.fields.map((f) => f.field),
      containsAll([
        'Gain',
        'Modulation type',
        'Modulation rate',
        'Noise gate',
        'Power Soak',
        'Reserved bits at byte 26',
        'Reserved bits at byte 30',
      ]),
    );
    expect(row.fields.first.after, contains('1/255'));
    expect(row.fields.last.after, '64');
  });
  testWidgets(
    'Compare local metadata and search for a single control on a phone',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final a = emptyLibrary('Before');
      final b = a.copyWith(
        name: 'After',
        presets: List.of(a.presets)
          ..[127] = a.presets.last.copyWith(
            name: 'End',
            author: 'Sam',
            values: {56: 100},
          )
          ..[0] = a.presets.first.copyWith(name: 'Intro'),
      );
      final report = BankComparison.libraries(a, b);
      expect(report.changes, hasLength(2));
      expect(
        report.changes.last.fields.map((f) => f.field),
        containsAll(['Author', 'Name', 'Gain']),
      );
      await tester.pumpWidget(
        MaterialApp(home: ComparisonPage(comparison: report)),
      );
      await tester.enterText(find.byType(TextField), 'gain');
      await tester.pumpAndSettle();
      expect(find.textContaining('32D'), findsOneWidget);
      expect(find.textContaining('Intro'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
