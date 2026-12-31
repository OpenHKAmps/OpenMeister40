import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/amp_faceplate.dart';
import 'package:openmeister40/ui/amp_hardware.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/preset_menu.dart';
import 'package:material_ui/material_ui.dart';

class _EditorHost {
  final changes = <int, int>{};
  final levelEdits = <(int, int)>[];
  bool nativeLevels = false;
  final actions = <EditorAction>[];
  final selections = <int>[];
  int slot = 0;
  bool storing = false;
  int? delayMs, delayRaw8;
  Map<int, int>? rawValues;
  String name = 'Airey Clean';
  String author = 'Sick Turkey';
  String? editableName;
  bool hardware = false;
  bool canRename = true;
  bool canEditAuthor = false;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1024, 748),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, update) => AmpEditor(
            createTapClock: tester.binding.clock.stopwatch,
            values: {...defaultValues, ...changes},
            onChange: (cc, raw) => update(() => changes[cc] = raw),
            onNativeLevel: !nativeLevels
                ? null
                : (field, code) => update(() {
                    levelEdits.add((field, code));
                    rawValues = {...?rawValues, field: code};
                  }),
            onDelayTime: delayRaw8 == null
                ? null
                : (code) => update(() {
                    delayRaw8 = code;
                    changes[4] = code >> 1;
                  }),
            slot: slot,
            delayMs: delayMs,
            delayRaw8: delayRaw8,
            rawValues: rawValues,
            storing: storing,
            names: List.generate(128, (i) => i == 0 ? name : 'Patch ${i + 1}'),
            onSelect: (i) => update(() {
              selections.add(i);
              slot = i;
            }),
            libraryName: 'Factory presets',
            hardware: hardware,
            onAction: (action) {
              actions.add(action);
              if (action == EditorAction.store) {
                update(() => storing = !storing);
              }
            },
            editableName: editableName,
            onRename: canRename ? (text) => update(() => name = text) : null,
            author: author,
            onAuthor: canEditAuthor
                ? (text) => update(() => author = text)
                : null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('Double-tap resets only the 13 continuous panel dials', (
    tester,
  ) async {
    const dials = {1, 4, 21, 22, 23, 24, 25, 26, 27, 28, 29, 56, 57};
    final host = _EditorHost()..delayRaw8 = 107;
    host.changes.addEntries(dials.map((cc) => MapEntry(cc, 42)));
    await host.open(tester);
    final controls = tester.widgetList<AmpControl>(find.byType(AmpControl));
    expect(
      controls
          .where((control) => control.onReset != null)
          .map((control) => control.key),
      unorderedEquals(dials.map((cc) => ValueKey('cc-$cc'))),
    );
    for (final cc in dials) {
      final dial = find.byKey(ValueKey('cc-$cc'));
      await tester.tap(dial);
      await tester.pump(const Duration(milliseconds: 90));
      expect(host.changes[cc], 42);
      await tester.tap(dial);
      await tester.pump();
      expect(host.changes[cc], 0);
    }
    await tester.pump(kDoubleTapMinTime);
    expect(host.delayRaw8, 0);
    expect(
      tester.widget<AmpControl>(find.byKey(const ValueKey('cc-4'))).value,
      '51 ms',
    );
    expect(host.changes.keys, unorderedEquals(dials));
    expect(host.actions, isEmpty);
  });

  testWidgets(
    'A double-tap cannot span presets, and Home targets the focused dial',
    (tester) async {
      final host = _EditorHost();
      await host.open(tester);
      final dial = find.byKey(const ValueKey('cc-56'));
      await tester.tap(dial);
      await tester.pump(const Duration(milliseconds: 80));
      host.slot = 1;
      await host.open(tester);
      await tester.tap(dial);
      await tester.pumpAndSettle();
      expect(host.changes, isEmpty);
      Focus.of(
        tester.element(
          find.descendant(of: dial, matching: find.byType(Listener)).last,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(host.changes, {56: 0});
    },
  );

  testWidgets('A second touch dragged on a dial adjusts instead of resetting', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester);
    final dial = find.byKey(const ValueKey('cc-56'));
    await tester.tap(dial);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.drag(dial, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(host.changes[56], greaterThan(byCc[56]!.initial));
  });

  for (final size in [const Size(1024, 748), const Size(320, 568)]) {
    testWidgets('Info and preset picker isolate faceplate input at $size', (
      tester,
    ) async {
      final host = _EditorHost();
      await host.open(tester, size: size);
      final dial = find.byKey(const ValueKey('cc-56'));
      final focus = Focus.of(
        tester.element(
          find.descendant(of: dial, matching: find.byType(Listener)).last,
        ),
      );
      for (final opener in [find.text('Info'), find.byType(AmpDisplay).first]) {
        focus.requestFocus();
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        await tester.tap(opener);
        await tester.pumpAndSettle();
        expect(focus.canRequestFocus, isFalse);
        expect(find.semantics.byLabel('GLOBAL MUTE'), findsNothing);
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<AmpControl>(),
            isNull,
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(focus.canRequestFocus, isTrue);
      }
      expect(host.changes, isEmpty);
    });

    testWidgets('Armed picker uses the stepped destination at $size', (
      tester,
    ) async {
      final host = _EditorHost()..storing = true;
      await host.open(tester, size: size);
      final step = find.text('UP').first;
      await tester.ensureVisible(step);
      await tester.pumpAndSettle();
      await tester.tap(step);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Store to preset 5'), findsOneWidget);
      final name = find.byType(AmpDisplay).first;
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(tester.widget<PresetMenu>(find.byType(PresetMenu)).slot, 4);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(host.slot, 4);
    });
  }

  testWidgets('Wheel over gain scrolls compact controls without editing', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester, size: const Size(320, 568));
    final gain = find.byKey(const ValueKey('cc-56'));
    final before = tester.getCenter(gain);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: before, scrollDelta: const Offset(0, 120)),
    );
    await tester.pumpAndSettle();
    expect(host.changes, isEmpty);
    expect(tester.getCenter(gain).dy, lessThan(before.dy));
  });

  testWidgets('large landscape iPad uses full width and retains hit targets', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester, size: const Size(1376, 1004));
    final left = tester.getCenter(find.text('Info'));
    final right = tester.getCenter(find.text('Library'));
    expect(left.dx, lessThan(80));
    expect(right.dx, greaterThan(1296));
    await tester.tap(find.text('Library'));
    expect(host.actions, [EditorAction.library]);
  });

  for (final size in const [
    Size(1024, 748),
    Size(1440, 900),
    Size(320, 568),
    Size(812, 375),
    Size(768, 1024),
  ]) {
    testWidgets('Editor scales, reflows and opens Info at $size', (
      tester,
    ) async {
      final host = _EditorHost();
      await host.open(tester, size: size);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search amplifier documentation'));
      await tester.pumpAndSettle();
      expect(host.actions, [EditorAction.info]);
      await tester.ensureVisible(find.text('GLOBAL SETTINGS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GLOBAL SETTINGS'));
      expect(host.actions.last, EditorAction.settings);
    });
  }

  testWidgets('Knob drag, sector switch, direct BPM and value overlay', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester);
    await tester.drag(
      find.byKey(const ValueKey('cc-56')),
      const Offset(0, -90),
    );
    await tester.pumpAndSettle();
    expect(host.changes[56], greaterThan(byCc[56]!.initial));
    await tester.tap(find.byKey(const ValueKey('cc-31')));
    await tester.pumpAndSettle();
    expect(byCc[31]!.indexFor(host.changes[31]!), 1);
    await tester.tap(find.text('BOOST'));
    await tester.pumpAndSettle();
    expect(host.changes[64], 127);
    await tester.tap(find.byType(AmpDisplay).at(2));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '100');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(host.changes[4], delayRawForMs(600));
    await tester.pumpAndSettle();
    final values = tester.widgetList<SegmentText>(find.byType(SegmentText));
    expect(
      values.map((segment) => segment.text),
      contains('${delayMsForRaw(host.changes[4]!)}'),
    );
  });

  Finder lcd(String label) => find.byWidgetPredicate(
    (widget) => widget is AmpControl && widget.label == label,
  );

  Future<void> renameShortcut(WidgetTester tester, Finder display) async {
    Focus.of(
      tester.element(
        find.descendant(of: display, matching: find.byType(Listener)).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('Read-only APP and AMP displays keep only the picker action', (
    tester,
  ) async {
    for (final hardware in [false, true]) {
      // Even a host supplying both callbacks cannot edit hardware titles.
      final host = _EditorHost()
        ..hardware = hardware
        ..canRename = hardware
        ..canEditAuthor = hardware;
      await host.open(tester);
      for (final label in ['Preset name', 'Author']) {
        final display = lcd(label);
        final actions = tester.semantics.find(display).getSemanticsData();
        expect(actions.hasAction(SemanticsAction.longPress), isFalse);
        expect(actions.hasAction(SemanticsAction.tap), isTrue);
        expect(tester.widget<AmpControl>(display).onHold, isNull);
        await renameShortcut(tester, display);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(PresetMenu), findsNothing);
        await tester.tap(display);
        await tester.pumpAndSettle();
        expect(find.byType(PresetMenu), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('LCD placeholders never become editable preset names', (
    tester,
  ) async {
    for (final placeholder in ['Empty preset', 'No name']) {
      final host = _EditorHost()
        ..name = placeholder
        ..editableName = '';
      await host.open(tester);
      final title = lcd('Preset name');
      expect(tester.widget<AmpControl>(title).value, placeholder);
      expect(tester.widget<AmpControl>(lcd('Author')).onHold, isNull);
      await renameShortcut(tester, title);
      final input = tester.widget<TextField>(find.byType(TextField));
      expect(input.controller!.text, isEmpty);
      await tester.enterText(find.byType(TextField), 'My clean tone');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(host.name, 'My clean tone');
    }
  });

  testWidgets('Author editing is independent of name permission and value', (
    tester,
  ) async {
    final host = _EditorHost()
      ..canRename = false
      ..canEditAuthor = true
      ..editableName = '';
    await host.open(tester);
    expect(tester.widget<AmpControl>(lcd('Preset name')).onHold, isNull);
    await renameShortcut(tester, lcd('Author'));
    final input = tester.widget<TextField>(find.byType(TextField));
    expect(input.controller!.text, host.author);
    await tester.enterText(find.byType(TextField), 'Revised author');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(host.author, 'Revised author');
    expect(host.name, 'Airey Clean');
  });

  testWidgets(
    'Name tap selects and three second hold renames without opening menu',
    (tester) async {
      final host = _EditorHost();
      await host.open(tester);
      final name = find.byType(AmpDisplay).first;
      final gesture = await tester.startGesture(tester.getCenter(name));
      await tester.pump(const Duration(milliseconds: 2900));
      expect(find.byType(TextField), findsNothing);
      await tester.pump(const Duration(milliseconds: 101));
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Revised');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(host.name, 'Revised');
      expect(find.byType(PresetMenu), findsNothing);
      await tester.tap(name);
      await tester.pumpAndSettle();
      await tester.tap(find.text('4. PATCH 4'));
      await tester.pumpAndSettle();
      expect(host.slot, 3);
      await tester.tap(find.text('UP').first);
      await tester.pumpAndSettle();
      expect(host.slot, 3);
      await tester.tap(find.bySemanticsLabel('Preset D'));
      await tester.pumpAndSettle();
      expect(host.slot, 7);
    },
  );

  testWidgets('BANK wraps and stages without changing, arming or recalling', (
    tester,
  ) async {
    final host = _EditorHost()..slot = 2;
    await host.open(tester);
    final pedal = find.bySemanticsLabel('Preset C');
    String state() => tester.getSemantics(pedal).value;
    Future<void> press(String label) async {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pumpAndSettle();
    }

    await press('BANK DOWN');
    expect(state(), 'Pending, bank 32');
    expect(host.selections, isEmpty);
    expect(tester.widget<AmpDisplay>(find.byType(AmpDisplay).first).number, 3);
    final hold = await tester.startGesture(
      tester.getCenter(find.text('STORE')),
    );
    await tester.pump(const Duration(seconds: 3));
    await hold.up();
    await tester.pumpAndSettle();
    expect(host.actions, isEmpty);
    expect(host.selections, isEmpty);
    await press('BANK UP');
    expect(state(), 'Selected');
    await press('BANK DOWN');
    await press('Preset D');
    expect(host.selections, [127]);
    await press('PRESET UP');
    expect(host.selections, [127, 0]);
    await press('PRESET DOWN');
    expect(host.selections, [127, 0, 127]);
    await press('BANK UP');
    await press('PRESET DOWN');
    expect(host.selections.last, 2);
    expect(state(), 'Selected');
  });

  testWidgets('a pending bank follows the picker and Escape cancels browsing', (
    tester,
  ) async {
    final host = _EditorHost()..hardware = true;
    await host.open(tester);
    await tester.tap(find.bySemanticsLabel('BANK UP'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AmpDisplay).first);
    await tester.pumpAndSettle();
    expect(tester.widget<PresetMenu>(find.byType(PresetMenu)).slot, 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PresetMenu), findsNothing);
    expect(host.selections, isEmpty);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Preset A')).value,
      'Selected',
    );
    await tester.tap(find.bySemanticsLabel('BANK UP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('STORE'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Store to preset 1'), findsOneWidget);
    expect(host.selections, isEmpty);
  });

  testWidgets('Keyboard steps gain and long Store is a single action', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester);
    final dial = find.byKey(const ValueKey('cc-56'));
    Focus.of(
      tester.element(
        find.descendant(of: dial, matching: find.byType(Listener)).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(host.changes[56], byCc[56]!.initial + 1);
    final touch = await tester.startGesture(
      tester.getCenter(find.text('STORE')),
    );
    await tester.pump(const Duration(seconds: 3));
    await touch.up();
    expect(host.actions, [EditorAction.storeHold]);
  });

  testWidgets(
    'Armed bank browsing waits for a letter and cancellation clears the destination',
    (tester) async {
      final host = _EditorHost();
      await host.open(tester);
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await tap('STORE');
      await tap('UP');
      expect(host.slot, 0);
      await tap('STORE');
      expect(host.storing, isFalse);
      await tap('STORE');
      await tap('UP');
      await tap('UP');
      expect(host.slot, 0);
      await tester.tapAt(const Offset(446, 632)); // Held destination C, bank 3.
      await tester.pumpAndSettle();
      expect(host.slot, 10);
    },
  );

  test('Delay Time pointer interpolates the three GM40 sweep segments', () {
    const panel = AmpFaceplate();
    for (final (time, travel) in [
      (0.0, 0.0),
      (.2665, .41),
      (.533, .82),
      (.749, .906),
      (.965, .992),
      (.9825, .996),
      (1.0, 1.0),
    ]) {
      expect(panel.delayPosition(51 + time * 1309), closeTo(travel, 1e-10));
    }
  });

  testWidgets(
    'Screen readers distinguish every native step, including 0 to 1',
    (tester) async {
      final host = _EditorHost()
        ..nativeLevels = true
        ..rawValues = {29: 0};
      await host.open(tester);
      final dial = find.byKey(const ValueKey('cc-29'));
      final node = find.semantics.byLabel('Reverb level');
      final readout = find.descendant(
        of: dial,
        matching: find.byType(SegmentText),
      );
      final describe = tester.widget<AmpControl>(dial).stepDescription!;
      expect(List.generate(256, describe).toSet(), hasLength(256));
      expect(tester.widget<SegmentText>(readout).text, '0');
      expect(tester.semantics.find(dial).value, '0.0%, 0 of 255');
      expect(tester.semantics.find(dial).increasedValue, '0.4%, 1 of 255');
      tester.semantics.increase(node);
      await tester.pump();
      expect(tester.widget<SegmentText>(readout).text, '0');
      expect(tester.semantics.find(dial).value, '0.4%, 1 of 255');
      expect(tester.semantics.find(dial).decreasedValue, '0.0%, 0 of 255');
      expect(tester.semantics.find(dial).increasedValue, '0.8%, 2 of 255');
      tester.semantics.decrease(node);
      await tester.pump();
      expect(host.levelEdits, [(29, 1), (29, 0)]);
      expect(host.changes, isEmpty);
    },
  );

  testWidgets('All native levels step across both sides of a MIDI boundary', (
    tester,
  ) async {
    const levels = {1, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57};
    expect(nativeLevelFields, levels);
    final host = _EditorHost()
      ..nativeLevels = true
      ..rawValues = {for (final field in levels) field: 126};
    await host.open(tester);
    for (final field in levels) {
      final dial = find.byKey(ValueKey('cc-$field'));
      AmpControl control() => tester.widget<AmpControl>(dial);
      // 126 and 127 both project to CC value 63 but round to 49% and 50%.
      expect(control().value, '49.4%, 126 of 255');
      expect(control().stepDescription!(1), '49.8%, 127 of 255');
      control().onAdjust!(1);
      await tester.pump();
      expect(control().value, '49.8%, 127 of 255');
      expect(control().stepDescription!(-1), '49.4%, 126 of 255');
      control().onAdjust!(1);
      await tester.pump();
      control().onAdjust!(-1);
      await tester.pump();
      expect(host.levelEdits, [(field, 127), (field, 128), (field, 127)]);
      host.levelEdits.clear();
    }
    expect(host.changes, isEmpty);
  });

  testWidgets('Native gain supports wheel, keys, reset and full drag range', (
    tester,
  ) async {
    final host = _EditorHost()
      ..nativeLevels = true
      ..rawValues = {56: 2};
    await host.open(tester);
    final dial = find.byKey(const ValueKey('cc-56'));
    Focus.of(
      tester.element(
        find.descendant(of: dial, matching: find.byType(Listener)).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(dial),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pump();
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(host.levelEdits, [(56, 1), (56, 0), (56, 1)]);
    // Even a 0% readout can have a nonzero native low bit.
    await tester.tap(dial);
    await tester.pump(const Duration(milliseconds: 90));
    expect(host.rawValues![56], 1);
    await tester.tap(dial);
    await tester.pump(kDoubleTapTimeout);
    expect(host.rawValues![56], 0);
    await tester.drag(dial, const Offset(0, -220));
    await tester.pumpAndSettle();
    final maximum = tester.widget<AmpControl>(dial);
    expect(maximum.value, '100.0%, 255 of 255');
    expect(maximum.stepDescription!(1), '100.0%, 255 of 255');
    expect(host.rawValues![56], 255);
    host.levelEdits.clear();
    maximum.onAdjust!(1);
    expect(host.levelEdits, isEmpty);
    await tester.drag(dial, const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(host.rawValues![56], 0);
    expect(host.changes, isEmpty);
  });

  testWidgets('Level editing requires both a native callback and field data', (
    tester,
  ) async {
    final host = _EditorHost()..rawValues = {56: 107};
    host.changes.addAll({56: 53, 57: 53});
    await host.open(tester);
    Future<void> increase(int cc) async {
      tester.widget<AmpControl>(find.byKey(ValueKey('cc-$cc'))).onAdjust!(1);
      await tester.pump();
    }

    await increase(56);
    expect(host.changes[56], 54);
    host.nativeLevels = true;
    await host.open(tester);
    await increase(57);
    expect(host.changes[57], 54);
    expect(host.levelEdits, isEmpty);
    await increase(56);
    expect(host.levelEdits, [(56, 108)]);
  });

  testWidgets('Rate has 64 distinct keyboard and accessibility steps', (
    tester,
  ) async {
    final host = _EditorHost()..changes[26] = 0;
    await host.open(tester);
    final dial = find.byKey(const ValueKey('cc-26'));
    Focus.of(
      tester.element(
        find.descendant(of: dial, matching: find.byType(Listener)).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    String label(int step) => '${(100 * step.clamp(0, 63) / 63).round()}%';
    for (var step = 0; step <= 63; step++) {
      final control = tester.widget<AmpControl>(dial);
      expect(control.value, label(step));
      expect(control.stepDescription!(1), label(step + 1));
      expect(control.stepDescription!(-1), label(step - 1));
      expect(host.changes[26], modulationRateControl(step));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    expect(host.changes[26], 127);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(dial),
        scrollDelta: const Offset(0, 1),
      ),
    );
    await tester.pump();
    expect(host.changes[26], modulationRateControl(62));
    await tester.drag(dial, const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(host.changes[26], 0);
    expect(host.changes.keys, [26]);
  });

  testWidgets('Native rate controls the readout and the embedded type speed', (
    tester,
  ) async {
    final host = _EditorHost()..rawValues = {12: 39};
    await host.open(tester);
    final dial = tester.widget<AmpControl>(find.byKey(const ValueKey('cc-26')));
    expect(dial.value, '62%');
    expect(dial.stepDescription!(1), '63%');
    await tester.tap(find.text('PH'));
    await tester.pumpAndSettle();
    expect(host.changes, {12: 64 + 19});
    dial.onAdjust!(1);
    await tester.pump();
    expect(host.changes[26], modulationRateControl(40));
  });

  testWidgets('Time dial, wheel, arrow keys and tap use all eight bits', (
    tester,
  ) async {
    final host = _EditorHost()..delayRaw8 = 106;
    host.changes[4] = 53;
    await host.open(tester);
    final dial = find.byKey(const ValueKey('cc-4'));
    expect(tester.widget<AmpControl>(dial).stepDescription!(1), '600 ms');
    Focus.of(
      tester.element(
        find.descendant(of: dial, matching: find.byType(Listener)).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(host.delayRaw8, 107);
    expect(host.changes[4], 53);
    expect(tester.widget<AmpControl>(dial).value, '600 ms');
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(dial),
        scrollDelta: const Offset(0, 1),
      ),
    );
    await tester.pump();
    expect(host.delayRaw8, 106);
    await tester.drag(dial, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(host.delayRaw8, 255);
    expect(tester.widget<AmpControl>(dial).value, '1360 ms');
    await tester.tap(find.text('TAP TEMPO'));
    await tester.pump(const Duration(microseconds: 500400));
    await tester.tap(find.text('TAP TEMPO'));
    await tester.pump();
    expect(host.delayRaw8, 88);
    expect(host.changes.keys, [4]);
  });

  testWidgets('Display preserves the finer preset time and matching BPM', (
    tester,
  ) async {
    final host = _EditorHost()..delayMs = 451;
    host.changes[4] = delayRawForMs(451);
    await host.open(tester);
    await tester.pumpAndSettle();
    final values = tester.widgetList<SegmentText>(find.byType(SegmentText));
    expect(values.map((segment) => segment.text), containsAll(['451', '133']));
    final dial = tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byKey(const ValueKey('cc-4')),
            matching: find.byType(CustomPaint),
          ),
        )
        .map((paint) => paint.painter)
        .whereType<AmpHardware>()
        .single;
    // 451 ms has the indicator just left of noon in the factory reference.
    expect(dial.angle, closeTo(-.125, .033));
  });

  testWidgets(
    'Use eight-bit percentages and calculate tempo before rounding time',
    (tester) async {
      final host = _EditorHost()
        ..delayRaw8 = 13
        ..delayMs = 118
        ..rawValues = {
          28: 45,
          25: 154,
          56: 154,
          27: 69,
          57: 242,
          21: 173,
          12: 128,
        };
      await host.open(tester);
      await tester.pumpAndSettle();
      final values = tester
          .widgetList<SegmentText>(find.byType(SegmentText))
          .map((s) => s.text);
      expect(
        values,
        containsAll(['510', '118', '18', '60', '27', '95', '68', '0']),
      );
      expect(values.where((s) => s == '60'), hasLength(2));
      expect(values, isNot(contains('508')));
    },
  );

  testWidgets('Store ignores secondary buttons and canceled holds', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester);
    final point = tester.getCenter(find.text('STORE'));
    final right = await tester.startGesture(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(seconds: 4));
    await right.up();
    final drag = await tester.startGesture(point);
    await drag.moveBy(const Offset(100, 0));
    await tester.pump(const Duration(seconds: 4));
    await drag.up();
    final interrupted = await tester.startGesture(point);
    await tester.pump(const Duration(seconds: 2));
    await interrupted.cancel();
    await tester.pump(const Duration(seconds: 2));
    expect(host.actions, isEmpty);
  });

  testWidgets('Keyboard browsing waits for Enter and can dismiss with Escape', (
    tester,
  ) async {
    final host = _EditorHost();
    await host.open(tester);
    Future<void> key(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    Future<void> open() async {
      await tester.tap(find.byType(AmpDisplay).first);
      await tester.pumpAndSettle();
    }

    await open();
    await key(LogicalKeyboardKey.end);
    expect(host.slot, 0);
    expect(find.text('128. PATCH 128'), findsOneWidget);
    await key(LogicalKeyboardKey.escape);
    expect(find.byType(PresetMenu), findsNothing);
    expect(host.slot, 0);
    await open();
    await key(LogicalKeyboardKey.end);
    await key(LogicalKeyboardKey.arrowUp);
    await key(LogicalKeyboardKey.enter);
    expect(host.slot, 126);
  });

  testWidgets(
    'Selector labels jump to a channel or effect without stepping through others',
    (tester) async {
      final host = _EditorHost();
      await host.open(tester);
      await tester.tap(find.text('ULTRA'));
      await tester.pumpAndSettle();
      expect(byCc[31]!.indexFor(host.changes[31]!), 3);
      await tester.tap(find.text('PH'));
      await tester.pumpAndSettle();
      expect(byCc[12]!.indexFor(host.changes[12]!), 2);
      await tester.tap(find.text('AMP'));
      expect(host.actions, [EditorAction.memory]);
    },
  );
}
