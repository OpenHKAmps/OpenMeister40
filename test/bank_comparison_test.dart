import 'package:flutter/services.dart';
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

  for (final size in [const Size(1024, 748), const Size(320, 568)]) {
    testWidgets('Expand, copy and collapse a slot at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final original = GmPreset.fromBytes(List.filled(32, 0));
      final bank = List.filled(128, original);
      final before = GmSysex.reportBank(bank);
      bank[0] = GmPreset.fromBytes(
        original.bytes.toList()
          ..[1] = 1
          ..[25] = 67,
      );
      bank[127] = GmPreset.fromBytes(original.bytes.toList()..[26] = 23);
      final report = BankComparison.frames(
        before,
        GmSysex.reportBank(bank),
        target: 'Edited bank',
      );
      await tester.pumpWidget(
        MaterialApp(home: ComparisonPage(comparison: report)),
      );
      final first = find.textContaining('1 · 1A');
      final last = find.textContaining('128 · 32D');
      expect(find.text('AMP to Edited bank'), findsOneWidget);
      final gain = find.text('0% (0/255) to 0% (1/255)');
      final type = find.text('Chorus to Flanger');
      final rate = find.text('0/63 to 3/63');
      final reserved = find.text('0 to 23');
      expect(gain, findsNothing);
      final tile = find.ancestor(
        of: first,
        matching: find.byType(ExpansionTile),
      );
      final collapsedHeight = tester.getSize(tile).height;
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(gain, findsOneWidget);
      expect(type, findsOneWidget);
      expect(rate, findsOneWidget);
      expect(reserved, findsNothing);
      final expansion = tester.getSize(tile).height - collapsedHeight;
      expect(expansion, inInclusiveRange(90, 260));
      expect(
        tester.getBottomLeft(gain).dy,
        lessThan(tester.getTopLeft(type).dy),
      );
      expect(
        tester.getBottomLeft(type).dy,
        lessThan(tester.getTopLeft(rate).dy),
      );
      // Only search needs an editor. Values share a selectable text region.
      expect(find.byType(EditableText), findsOneWidget);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      final context = tester.element(gain);
      Actions.invoke(
        context,
        const SelectAllTextIntent(SelectionChangedCause.keyboard),
      );
      Actions.invoke(context, CopySelectionTextIntent.copy);
      await tester.pump();
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      expect(copied, contains('0% (0/255) to 0% (1/255)'));
      expect(copied, contains('Chorus to Flanger'));
      expect(copied, contains('0/63 to 3/63'));

      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(gain, findsNothing);
      expect(tester.getSize(tile).height, collapsedHeight);
      await tester.enterText(find.byType(TextField), '32d');
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(reserved, findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(reserved, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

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
