import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/amp_editor.dart';

void main() {
  testWidgets(
    'Hover and hold preview the tone. Only a tap reverts or redoes.',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const preview = 'Physical AMP\nGain 69 → 45\nBoost On → Off';
      var taps = 0;
      Future<void> show({
        bool redo = false,
        bool storing = false,
        String message = preview,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AmpEditor(
              hardware: true,
              values: defaultValues,
              names: List.filled(128, 'Tone'),
              slot: 0,
              libraryName: 'AMP',
              onAction: (_) => fail('Unexpected editor action'),
              onChange: (_, _) => fail('Unexpected control edit'),
              onRename: (_) {},
              onSelect: (_) {},
              storing: storing,
              redo: redo,
              revertPreview: redo ? 'Gain 45 → 69' : message,
              onRevert: () => taps++,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show();
      final button = find.text('REVERT');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text(preview), findsOneWidget);
      await mouse.removePointer();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(preview), findsNothing);
      await tester.longPress(button);
      await tester.pumpAndSettle();
      expect(find.text(preview), findsOneWidget);
      expect(taps, 0);
      await tester.tap(button);
      expect(taps, 1);
      await show(redo: true);
      await tester.tap(find.text('REDO'));
      expect(taps, 2);
      await show(storing: true);
      await tester.tap(button);
      expect(taps, 2);

      await tester.binding.setSurfaceSize(const Size(844, 390));
      final lines = List.generate(22, (i) => 'Control $i → 50').join('\n');
      await show(message: lines);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.longPress(button);
      await tester.pumpAndSettle();
      final scroll = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.child is Text &&
            (widget.child as Text).data == lines,
      );
      final text = find.text(lines);
      final top = tester.getTopLeft(text).dy;
      expect(
        tester.getSize(scroll).height,
        lessThan(tester.getSize(text).height),
      );
      await tester.drag(scroll, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(text).dy, lessThan(top));
      expect(taps, 2);
    },
  );
}
