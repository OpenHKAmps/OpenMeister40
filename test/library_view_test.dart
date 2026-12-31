import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/ui/library_view.dart';
import 'package:openmeister40/ui/preset_menu.dart';

LibrarySource _bank(String title, {int? index}) => LibrarySource(
  title: title,
  index: index,
  names: List.generate(128, (i) => '$title ${i + 1}'),
  presets: List.generate(128, (i) => {56: (i + (index ?? 0)) % 128}),
);

void main() {
  final destination = _bank('Live');
  final source = _bank('Jazz', index: 1);

  test(
    'draft preserves source identity, slot count and complete undo history',
    () {
      final draft = LibraryDraft(destination);
      draft.move(127, 0);
      expect(draft.entries.first.slot, 127);
      draft.replace(1, source.entry(14).renamed('Set opener'));
      draft.insert(2, draft.entries[1]);
      draft.replace(1, const LibraryEntry.empty());
      expect(draft.entries[1].source, isNull);
      expect(draft.entries[2].source, same(source));
      expect(draft.entries[2].slot, 14);
      expect(draft.entries[2].values, {56: 15});
      draft.delete(1);
      expect(draft.entries[1].name, 'Set opener');
      expect(draft.entries.last.source, isNull);
      expect(draft.entries, hasLength(128));
      for (var i = 0; i < 5; i++) {
        draft.undo();
      }
      expect(draft.dirty, isFalse);
      expect(draft.entries.map((entry) => entry.name), destination.names);
      expect(source.names[14], 'Jazz 15');
    },
  );

  late List<LibraryEntry>? saved;
  late int closes;
  late int imports;
  late int selected;

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1024, 768),
    Future<bool> Function(List<LibraryEntry>)? onSave,
    Future<bool> Function(LibrarySave)? onCommit,
    TargetPlatform target = TargetPlatform.macOS,
  }) async {
    saved = null;
    closes = imports = 0;
    selected = -1;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(platform: target),
        home: Scaffold(
          body: LibraryView(
            names: destination.names,
            authors: const ['Guest artist'],
            title: destination.title,
            presets: destination.presets,
            sources: [source],
            activeIndex: onCommit == null ? null : 0,
            onCommit: onCommit,
            selected: 0,
            onSelect: (slot) => selected = slot,
            onSave:
                onSave ??
                (items) async {
                  saved = items;
                  return true;
                },
            onClose: () => closes++,
            onImport: () => imports++,
            onExport: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder row(String pane, int slot) => find.byKey(ValueKey('$pane-$slot'));

  testWidgets(
    'cross-memory drag copies, destination drag moves and save commits once',
    (tester) async {
      await start(tester);
      Future<void> drag(Finder from, Finder to) async {
        final gesture = await tester.startGesture(tester.getCenter(from));
        await gesture.moveBy(const Offset(25, 0));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(to));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await drag(row('source', 0), row('destination', 1));
      expect(find.text('2. Jazz 1'), findsOneWidget);
      await drag(row('destination', 1), row('destination', 3));
      expect(find.text('4. Jazz 1'), findsOneWidget);
      expect(find.text('2. Live 3'), findsOneWidget);
      expect(saved, isNull);
      await tap(tester, find.text('Save'));
      expect(saved![3].source, same(source));
      expect(saved![3].slot, 0);
      expect(closes, 1);
    },
  );

  testWidgets('mobile tap to copy, compare, undo and search all 128 slots', (
    tester,
  ) async {
    await start(tester, size: const Size(320, 480), target: TargetPlatform.iOS);
    await tap(tester, find.byTooltip('Source'));
    await tap(tester, row('source', 1));
    await tap(tester, row('destination', 0));
    expect(find.text('1. Jazz 2'), findsOneWidget);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Compare'));
    expect(find.textContaining('1 → 2'), findsOneWidget);
    await tap(tester, find.text('Done'));
    await tap(tester, find.byTooltip('Undo'));
    expect(find.text('1. Live 1 - Guest artist'), findsOneWidget);
    await tap(tester, find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField), 'live 128');
    await tester.pumpAndSettle();
    await tap(tester, row('destination', 127));
    expect(selected, 127);
    expect(saved, isNull);
  });

  testWidgets('rename is staged, discard and navigation require intent', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.byTooltip('Preset 2 actions'));
    await tap(tester, find.text('Rename'));
    await tester.enterText(find.byType(TextFormField), 'Encore');
    await tap(tester, find.text('Apply'));
    expect(find.text('2. Encore'), findsOneWidget);
    await tap(tester, find.byTooltip('Show library tools'));
    await tap(tester, find.byTooltip('Import'));
    await tap(tester, find.text('Cancel'));
    expect(imports, 0);
    expect(find.text('2. Encore'), findsOneWidget);
    await tap(tester, find.text('Discard'));
    await tap(tester, find.widgetWithText(TextButton, 'Discard').last);
    expect(closes, 1);
    expect(saved, isNull);
  });

  testWidgets(
    'failed asynchronous save keeps draft and prevents double submit',
    (tester) async {
      var writes = 0;
      final waiting = Completer<bool>();
      await start(
        tester,
        onSave: (_) {
          writes++;
          return waiting.future;
        },
      );
      await tap(tester, row('source', 2));
      await tap(tester, row('destination', 0));
      await tap(tester, find.text('Save'));
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.pump();
      waiting.complete(false);
      await tester.pumpAndSettle();
      expect(writes, 1);
      expect(closes, 0);
      expect(find.text('1. Jazz 3'), findsOneWidget);
    },
  );

  testWidgets(
    'picker initially shows the last preset and selects a zero-based index',
    (tester) async {
      var result = -1;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 355,
              height: 430,
              child: PresetMenu(
                names: destination.names,
                slot: 127,
                onSelect: (i) => result = i,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('128. LIVE 128'));
      expect(result, 127);
    },
  );

  testWidgets('switch source mid-draft without changing existing copies', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, row('source', 2));
    await tap(tester, row('destination', 4));
    await tap(tester, find.text('Choose source…'));
    await tap(
      tester,
      find.widgetWithText(CheckedPopupMenuItem<LibrarySource>, 'Live'),
    );
    await tap(tester, row('source', 0));
    await tap(tester, row('destination', 7));
    await tap(tester, find.text('Save'));
    expect(saved![4].source?.index, 1);
    expect(saved![4].slot, 2);
    expect(saved![7].source?.index, isNull);
    expect(saved![7].slot, 0);
    expect(saved![7].label, 'Live 1 - Guest artist');
    expect(saved![7].name, 'Live 1');
  });

  testWidgets('insertion warns before truncating, empty and delete differ', (
    tester,
  ) async {
    await start(tester);
    Future<void> action(String text) async {
      await tap(tester, find.byTooltip('Preset 2 actions'));
      await tap(tester, find.text(text));
    }

    await action('Duplicate');
    expect(find.textContaining('Live 128'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.text('3. Live 3'), findsOneWidget);
    await action('Duplicate');
    await tap(tester, find.text('Insert'));
    expect(find.text('3. Live 2'), findsOneWidget);
    await action('Empty');
    await tap(tester, find.text('Empty'));
    expect(find.text('2. Empty preset'), findsOneWidget);
    expect(find.text('3. Live 2'), findsOneWidget);
    await action('Delete');
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Save'));
    expect(saved![1].name, 'Live 2');
    expect(saved![2].name, 'Live 3');
    expect(saved!.last.source, isNull);
  });

  testWidgets('compact search keeps pending copy visible and cancelable', (
    tester,
  ) async {
    await start(tester, size: const Size(320, 480));
    await tap(tester, find.byTooltip('Source'));
    await tap(tester, row('source', 1));
    await tap(tester, find.byTooltip('Search'));
    await tester.binding.setSurfaceSize(const Size(320, 134));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'guest');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Cancel'));
    await tap(tester, row('destination', 0));
    expect(selected, 0);
    expect(saved, isNull);
  });

  testWidgets('compact search stays operable above a landscape keyboard', (
    tester,
  ) async {
    await start(tester, size: const Size(640, 320));
    await tap(tester, find.byTooltip('Show library tools'));
    await tap(tester, find.byTooltip('Search'));
    await tester.binding.setSurfaceSize(const Size(640, 134));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'guest');
    await tester.pumpAndSettle();
    await tap(tester, row('destination', 0));
    expect(selected, 0);
  });

  test(
    'destination drafts keep independent undo and immutable selection IDs',
    () {
      final left = _bank('Set list', index: 0);
      final right = _bank('Set list', index: 1);
      final space = DraftWorkspace(left);
      space.current.replace(0, right.entry(1));
      space.select(right);
      space.current.replace(0, left.entry(2));
      space.select(left);
      expect(space.current.entries[0].source?.index, 1);
      space.current.undo();
      expect(space.plan().map((step) => step.request.activateOnly), [
        false,
        true,
      ]);
      space.select(right);
      expect(space.current.entries[0].source?.index, 0);
      expect(
        () => space.select(
          LibrarySource(
            title: 'Backup',
            names: [],
            presets: [],
            index: 3,
            readOnly: true,
          ),
        ),
        throwsStateError,
      );
      space.create('Blank');
      expect(space.current.entries, hasLength(128));
      expect(space.current.entries.first.source, isNull);
      final plan = space.plan();
      expect(plan.last.request.activateOnly, isFalse);
      expect(plan.last.request.index, isNull);
      expect(plan.last.request.title, 'Blank');
    },
  );

  testWidgets(
    'switch destinations, cancel overwrite and retry only failed drafts',
    (tester) async {
      final saves = <LibrarySave>[];
      await start(
        tester,
        onCommit: (save) async {
          saves.add(save);
          return saves.length != 2;
        },
      );
      Future<void> choose(String title) async {
        await tap(tester, find.text('Choose destination…'));
        await tap(
          tester,
          find.widgetWithText(CheckedPopupMenuItem<Object>, title),
        );
      }

      await tap(tester, row('source', 2));
      await tap(tester, row('destination', 0));
      await choose('Jazz');
      await tap(tester, find.text('Choose source…'));
      await tap(
        tester,
        find.widgetWithText(CheckedPopupMenuItem<LibrarySource>, 'Live'),
      );
      await tap(tester, row('source', 5));
      await tap(tester, row('destination', 1));
      await choose('Live •');
      expect(find.text('1. Jazz 3'), findsOneWidget);
      await tap(tester, find.text('Save'));
      await tap(tester, find.text('Cancel'));
      expect(saves, isEmpty);
      await tap(tester, find.text('Save'));
      await tap(tester, find.text('Save changes'));
      expect(closes, 0);
      expect(saves.map((s) => s.index), [1, 0]);
      expect(saves.first.entries[1].source?.index, 0);
      expect(saves.last.entries[0].source?.index, 1);
      await tap(tester, find.text('Save'));
      await tap(tester, find.text('Save changes'));
      expect(saves.map((s) => s.index), [1, 0, 0]);
      expect(closes, 1);
    },
  );

  testWidgets('Save As creates a separate memory from a draft', (tester) async {
    final saves = <LibrarySave>[];
    await start(
      tester,
      size: const Size(320, 480),
      onCommit: (save) async {
        saves.add(save);
        return true;
      },
    );
    await tap(tester, find.byTooltip('Save As'));
    await tester.enterText(find.byType(TextFormField), 'Friday');
    await tap(tester, find.text('Apply'));
    expect(saves.single.title, 'Friday');
    expect(saves.single.index, isNull);
    expect(saves.single.activateOnly, isFalse);
    expect(saves.single.entries.first.source?.index, 0);
    expect(closes, 1);
  });

  testWidgets('a new empty memory is staged until saved', (tester) async {
    final saves = <LibrarySave>[];
    await start(
      tester,
      onCommit: (save) async {
        saves.add(save);
        return true;
      },
    );
    await tap(tester, find.text('Choose destination…'));
    await tap(tester, find.text('Empty memory'));
    await tester.enterText(find.byType(TextFormField), 'Monday');
    await tap(tester, find.text('Apply'));
    await tap(tester, row('source', 3));
    await tap(tester, row('destination', 4));
    expect(saves, isEmpty);
    await tap(tester, find.text('Save'));
    expect(saves.single.title, 'Monday');
    expect(saves.single.index, isNull);
    expect(saves.single.entries[4].source?.index, 1);
    expect(saves.single.entries[4].slot, 3);
    expect(saves.single.entries[3].source, isNull);
  });

  testWidgets('landscape manager keeps fourteen rows and anchored actions', (
    tester,
  ) async {
    await start(tester, size: const Size(1024, 748));
    expect(
      tester.getRect(row('source', 0)),
      const Rect.fromLTWH(15, 132, 497, 44),
    );
    expect(
      tester.getRect(row('destination', 13)),
      const Rect.fromLTWH(527, 704, 497, 44),
    );
    expect(find.byTooltip('Import'), findsNothing);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    final rename = tester.getRect(find.text('Rename'));
    expect(rename.top, greaterThan(176));
    expect(rename.left, closeTo(731, 2));
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    expect(find.text('Compare').hitTestable(), findsNothing);
    await tester.drag(find.text('Delete'), const Offset(0, -135));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Compare'));
    expect(find.text('Done'), findsOneWidget);
    await tap(tester, find.text('Done'));
    await tap(tester, find.byTooltip('Preset 14 actions'));
    expect(tester.getRect(find.text('Delete')).bottom, lessThan(704));
    await tester.tapAt(const Offset(25, 25));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Show library tools'));
    expect(find.byTooltip('Search'), findsOneWidget);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    expect(find.text('Copy to…').hitTestable(), findsOneWidget);
  });
}
