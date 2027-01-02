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
      final first = find.text('1A');
      final last = find.text('32D');
      expect(find.text('Compare Memories'), findsOneWidget);
      expect(find.text('AMP'), findsOneWidget);
      expect(find.text('Edited bank'), findsOneWidget);
      final gain = find.text('0% (0/255)');
      final changedGain = find.text('0% (1/255)');
      final type = find.text('Chorus');
      final rate = find.text('0/63');
      final reserved = find.text('23');
      expect(gain, findsNothing);
      final tile = find.ancestor(
        of: first,
        matching: find.byType(ExpansionTile),
      );
      final collapsedHeight = tester.getSize(tile).height;
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(gain, findsOneWidget);
      expect(changedGain, findsOneWidget);
      for (final (left, right) in [
        (gain, changedGain),
        (type, find.text('Flanger')),
        (rate, find.text('3/63')),
      ]) {
        expect(
          tester.getCenter(left).dy,
          closeTo(tester.getCenter(right).dy, 1),
        );
        expect(
          tester.getRect(left).right,
          lessThan(tester.getRect(right).left),
        );
      }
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
      expect(
        copied,
        matches(
          RegExp(
            r'Gain.*0% \(0/255\).*0% \(1/255\).*Modulation type.*Chorus.*Flanger.*Modulation rate.*0/63.*3/63',
            dotAll: true,
          ),
        ),
      );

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

  BankComparison fullBank() {
    final original = GmPreset.fromBytes(List.filled(32, 0));
    final edited = GmPreset.fromValues({
      ...original.values,
      56: 101,
      21: 133,
      30: 93,
    }, base: original);
    return BankComparison.frames(
      GmSysex.reportBank(List.filled(128, original)),
      GmSysex.reportBank(List.filled(128, edited)),
      target: 'Long name for the other memory at rehearsal',
    );
  }

  testWidgets('Names stay aligned when scrolling and filtering a full bank', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final report = fullBank();
    await tester.pumpWidget(
      MaterialApp(home: ComparisonPage(comparison: report)),
    );
    final left = find.text(report.before);
    final right = find.text(report.after);
    final heading = tester.getTopLeft(left);
    expect(heading.dx, lessThan(tester.getTopLeft(right).dx));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -630));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(left), heading);
    await tester.enterText(find.byType(TextField), '#128');
    await tester.pumpAndSettle();
    expect(find.text('32D').hitTestable(), findsOneWidget);
    expect(find.text('Gain'), findsOneWidget);
    expect(find.text('1A'), findsNothing);
    await tester.tap(find.byTooltip('Comparison details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Only differences are shown'), findsOneWidget);
    expect(find.text('32D').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('1A').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Large text and a short viewport keep both values reachable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final report = fullBank();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 480),
            textScaler: TextScaler.linear(2.0),
          ),
          child: ComparisonPage(comparison: report),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField), '#128');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Gain'));
    await tester.pumpAndSettle();
    expect(find.text('Gain').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
