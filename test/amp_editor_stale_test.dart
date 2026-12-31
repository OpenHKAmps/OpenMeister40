import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/amp_hardware.dart';
import 'package:material_ui/material_ui.dart';

Finder _control(String label) => find.byWidgetPredicate(
  (widget) => widget is AmpControl && widget.label == label,
);

class _Panel {
  final actions = <EditorAction>[];
  final selected = <int>[];
  final changed = <int>[];

  Future<void> show(
    WidgetTester tester, {
    bool awaiting = false,
    bool storing = false,
    bool hardware = true,
    bool known = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AmpEditor(
          values: {...defaultValues, 30: 0, 64: 127, 54: 127},
          muted: true,
          speakerConnected: false,
          globalEq: true,
          globalSoak: true,
          slot: 0,
          slotKnown: known,
          names: List.generate(128, (i) => 'Stored ${i + 1}'),
          hardware: hardware,
          connected: true,
          awaitingPanel: awaiting,
          storing: storing,
          libraryName: 'Test bank',
          onAction: actions.add,
          onSelect: selected.add,
          onChange: (id, _) => changed.add(id),
          onRename: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _size(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _shiftEnter(WidgetTester tester) async {
  final store = find.descendant(
    of: _control('STORE'),
    matching: find.byType(Listener),
  );
  Focus.of(tester.element(store.last)).requestFocus();
  await tester.pumpAndSettle();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(1024, 748), const Size(390, 844)]) {
    testWidgets('Waiting at $size conceals previous AMP tone and lamp states', (
      tester,
    ) async {
      await _size(tester, size);
      final panel = _Panel();
      await panel.show(tester);
      AmpControl control(String name) =>
          tester.widget<AmpControl>(_control(name));
      expect(control('Speaker off').value, 'On');
      await panel.show(tester, awaiting: true);
      expect(control('Preset name').value, 'AWAITING PANEL');
      expect(control('Preset slot').value, 'SLOT UNKNOWN');
      for (final label in [
        'Speaker off',
        'BOOST',
        'REVERB',
        'GLOBAL MUTE',
        'TAP TEMPO',
      ]) {
        expect(control(label).onTap, isNull, reason: label);
        expect(control(label).value, 'Awaiting panel', reason: label);
      }
      final paints = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter);
      expect(paints.whereType<SpeakerSymbol>().any((p) => p.jack), isFalse);
      final hardware = paints.whereType<AmpHardware>();
      expect(hardware.any((p) => p.global || p.changed), isFalse);
      // Show Values is a local display preference, independent of AMP state.
      expect(control('SHOW VALUES').value, 'On');
      expect(
        hardware.where((p) => p.active).map((p) => p.style),
        unorderedEquals([HardwareStyle.led, HardwareStyle.switchCap]),
      );
      expect(find.byKey(const ValueKey('cc-56')), findsNothing);
      expect(
        tester
            .widgetList<AmpDisplay>(find.byType(AmpDisplay))
            .map((w) => w.text),
        unorderedEquals(['AWAITING PANEL', 'SLOT UNKNOWN', '--', '--', '--']),
      );
      await tester.ensureVisible(_control('GLOBAL SETTINGS'));
      await tester.pumpAndSettle();
      await tester.tap(_control('GLOBAL SETTINGS'));
      expect(panel.actions, [EditorAction.settings]);
      expect(panel.changed, isEmpty);
      await panel.show(tester, known: false);
      expect(control('Preset name').value, 'CURRENT TONE');
      expect(control('Speaker off').value, 'On');
      expect(find.byKey(const ValueKey('cc-56')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final hardware in [false, true]) {
    testWidgets(
      'Armed STORE consumes hold and Shift+Enter while browsing (AMP $hardware)',
      (tester) async {
        await _size(tester, const Size(1024, 748));
        final panel = _Panel();
        await panel.show(tester, hardware: hardware, storing: true);
        await tester.tap(_control('BANK UP'));
        await tester.pumpAndSettle();
        expect(_control('Store to preset 5'), findsOneWidget);
        final gesture = await tester.startGesture(
          tester.getCenter(_control('STORE')),
        );
        await tester.pump(const Duration(seconds: 3));
        await gesture.up();
        await tester.pumpAndSettle();
        await _shiftEnter(tester);
        expect(panel.actions, isEmpty);
        expect(panel.selected, isEmpty);
        await tester.tap(_control('Store to preset 5'));
        expect(panel.selected, [4]);
        await tester.tap(_control('STORE'));
        expect(panel.actions, [EditorAction.store]);
        await panel.show(tester, hardware: hardware);
        await _shiftEnter(tester);
        expect(panel.actions, [EditorAction.store, EditorAction.storeHold]);
      },
    );
  }
}
