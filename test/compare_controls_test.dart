import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/amp_hardware.dart';

Finder _cc(int id) => find.byKey(ValueKey('cc-$id'));
Finder _control(String label) => find.byWidgetPredicate(
  (widget) => widget is AmpControl && widget.label == label,
);

/// Alternate two synthetic tones without creating a MIDI transport.
class _Panel {
  final edits = <(int, int)>[];
  final actions = <EditorAction>[];
  final selections = <int>[];
  int reviews = 0;
  int reverts = 0;
  bool comparing = false;
  int slot = 0;
  late StateSetter update;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1024, 748),
    bool hardware = true,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return AmpEditor(
              hardware: hardware,
              libraryName: hardware ? 'AMP' : 'APP',
              names: List.filled(128, 'Tone'),
              slot: slot,
              comparing: comparing,
              createTapClock: tester.binding.clock.stopwatch,
              speakerConnected: true,
              changed: const {56, 31, 54, 30},
              values: {
                ...defaultValues,
                30: 0,
                31: comparing ? 42 : 0,
                54: comparing ? 127 : 0,
                56: comparing ? 63 : 20,
              },
              rawValues: {4: 107, 12: 16, 56: comparing ? 127 : 40},
              onNativeLevel: (id, code) => edits.add((id, code)),
              onDelayTime: (code) => edits.add((4, code)),
              onChange: (id, value) => edits.add((id, value)),
              onReviewPower: hardware ? () => reviews++ : null,
              onRevert: () => reverts++,
              onAction: actions.add,
              onSelect: selections.add,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectUnchanged() {
    expect(edits, isEmpty);
    expect(reviews, 0);
    expect(reverts, 0);
    expect(find.byType(TextField), findsNothing);
  }
}

void main() {
  for (final size in [const Size(1024, 748), const Size(390, 844)]) {
    testWidgets('Compare exposes the stored controls as read-only at $size', (
      tester,
    ) async {
      final panel = _Panel()..comparing = true;
      await panel.open(tester, size: size, hardware: size.width > 400);
      for (final target in [
        for (final id in [...nativeLevelFields, 4, 26, 12, 31, 30]) _cc(id),
        for (final label in [
          'BOOST',
          'NOISE GATE',
          'FX LOOP',
          'MODULATION',
          'DELAY',
          'REVERB',
          'Speaker off',
          'TAP TEMPO',
          'Beats per minute',
          'REVERT',
        ])
          _control(label),
      ]) {
        final control = tester.widget<AmpControl>(target);
        expect(
          [
            control.onTap,
            control.onHold,
            control.onAdjust,
            control.onReset,
            control.onDrag,
            control.onDragEnd,
            control.stepDescription,
          ],
          everyElement(isNull),
          reason: control.label,
        );
        final semantics = tester
            .widget<Semantics>(
              find
                  .descendant(of: target, matching: find.byType(Semantics))
                  .first,
            )
            .properties;
        expect(semantics.enabled, isFalse, reason: control.label);
        expect(semantics.button, isNot(true));
        expect(semantics.slider, isNot(true));
        expect(
          find.descendant(of: target, matching: find.byType(CallbackShortcuts)),
          findsNothing,
        );
        final mouse = tester.widget<MouseRegion>(
          find.descendant(of: target, matching: find.byType(MouseRegion)).first,
        );
        expect(mouse.cursor, SystemMouseCursors.basic);
      }
      expect(tester.widget<AmpControl>(_cc(31)).value, 'Crunch');
      expect(tester.widget<AmpControl>(_control('REVERB')).value, 'On');
      expect(tester.widget<AmpControl>(_control('BOOST')).value, 'Off');
      expect(tester.widget<AmpControl>(_control('Speaker off')).value, 'On');
      final gain = _cc(56);
      expect(tester.widget<AmpControl>(gain).value, '49.8%, 127 of 255');
      expect(
        tester
            .widget<SegmentText>(
              find.descendant(of: gain, matching: find.byType(SegmentText)),
            )
            .text,
        '50',
      );
      for (final target in [gain, _cc(31), _control('REVERB'), _cc(30)]) {
        final cap = tester
            .widgetList<CustomPaint>(
              find.descendant(of: target, matching: find.byType(CustomPaint)),
            )
            .map((item) => item.painter)
            .whereType<AmpHardware>()
            .single;
        expect(cap.changed, isTrue);
      }
      final data = tester.semantics.find(gain).getSemanticsData();
      expect(data.value, '49.8%, 127 of 255');
      for (final action in [
        SemanticsAction.increase,
        SemanticsAction.decrease,
        SemanticsAction.tap,
        SemanticsAction.customAction,
      ]) {
        expect(data.hasAction(action), isFalse);
      }
      panel.expectUnchanged();
    });
  }

  testWidgets('Compare blocks tone gestures and preserves utility actions', (
    tester,
  ) async {
    final panel = _Panel()..comparing = true;
    await panel.open(tester);
    for (final target in [
      _cc(31),
      _cc(30),
      _cc(12),
      find.text('ULTRA'),
      find.text('PH'),
      find.text('5 W'),
      _control('Speaker off'),
      _control('BOOST'),
      _control('Beats per minute'),
      _control('TAP TEMPO'),
    ]) {
      await tester.tapAt(tester.getCenter(target));
    }
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(_control('TAP TEMPO'));
    final gain = _cc(56);
    await tester.drag(gain, const Offset(0, -60));
    await tester.tap(gain);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(gain);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(gain),
        scrollDelta: const Offset(0, 1),
      ),
    );
    await tester.pumpAndSettle();
    panel.expectUnchanged();
    await tester.tap(_control('Memory selector'));
    await tester.tap(_control('Preset C'));
    await tester.tap(_control('STORE'));
    await tester.tap(_control('GLOBAL MUTE'));
    await tester.tap(_control('COMPARE'));
    expect(panel.selections, [2]);
    expect(panel.actions, [
      EditorAction.memory,
      EditorAction.store,
      EditorAction.mute,
      EditorAction.compare,
    ]);
  });

  testWidgets(
    'Old gestures and callbacks cannot cross Compare in either direction',
    (tester) async {
      final panel = _Panel();
      await panel.open(tester);
      final gain = _cc(56);
      Focus.of(
        tester.element(
          find.descendant(of: gain, matching: find.byType(Listener)).last,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      final old = tester.widget<AmpControl>(gain);
      final taps = [
        old.onReset!,
        for (final target in [
          _cc(31),
          _cc(30),
          _control('Speaker off'),
          _control('REVERB'),
          _control('Beats per minute'),
          _control('TAP TEMPO'),
          _control('REVERT'),
        ])
          tester.widget<AmpControl>(target).onTap!,
        tester
            .widget<GestureDetector>(
              find
                  .ancestor(
                    of: find.text('5 W'),
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            )
            .onTap!,
      ];
      final gesture = await tester.startGesture(tester.getCenter(gain));
      panel.update(() => panel.comparing = true);
      await tester.pump();
      await gesture.moveBy(const Offset(0, -80));
      await gesture.up();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      for (final comparing in [true, false]) {
        panel.update(() => panel.comparing = comparing);
        await tester.pump();
        old.onAdjust!(1);
        old.onDrag!(10);
        for (final tap in taps) {
          tap();
        }
        await tester.pumpAndSettle();
        panel.expectUnchanged();
      }
      tester.widget<AmpControl>(gain).onAdjust!(1);
      await tester.tap(_control('REVERT'));
      expect(panel.edits, [(56, 41)]);
      expect(panel.reverts, 1);
    },
  );

  testWidgets(
    'An open BPM dialog cannot survive a Compare or preset round trip',
    (tester) async {
      final panel = _Panel();
      await panel.open(tester);
      for (final compare in [true, false]) {
        await tester.tap(_control('Beats per minute'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '120');
        for (final moved in [true, false]) {
          panel.update(() {
            if (compare) {
              panel.comparing = moved;
            } else {
              panel.slot = moved ? 1 : 0;
            }
          });
          await tester.pump();
        }
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        panel.expectUnchanged();
      }
    },
  );
}
