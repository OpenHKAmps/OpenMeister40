import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/ui/library_view.dart';
import 'package:openmeister40/ui/preset_menu.dart';

LibrarySource _bank(String title, {int? index}) => LibrarySource(
  title: title,
  index: index,
  names: List.generate(128, (i) => '$title ${i + 1}'),
  presets: List.generate(128, (i) => {56: (i + (index ?? 0)) % 128, 4: 53}),
  delayCodes: List.generate(128, (i) => i.isEven ? 106 : 107),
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
      expect(draft.entries[2].values, {56: 15, 4: 53});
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
    String? title,
    LibrarySource? leftBank,
    LibrarySource? rightBank,
    Future<bool> Function(List<LibraryEntry>)? onSave,
    Future<bool> Function(LibrarySave)? onCommit,
    TargetPlatform target = TargetPlatform.macOS,
  }) async {
    saved = null;
    final initial = rightBank ?? destination;
    closes = imports = 0;
    selected = -1;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(platform: target),
        home: Scaffold(
          body: LibraryView(
            names: initial.names,
            originalNames: initial.originalNames,
            emptySlots: initial.emptySlots,
            authors: rightBank == null
                ? const ['Guest artist']
                : initial.authors,
            title: title ?? initial.title,
            presets: initial.presets,
            nativeValues: initial.nativeValues,
            delayCodes: initial.delayCodes,
            sources: [leftBank ?? source],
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

  Future<void> undo(WidgetTester tester) async {
    if (find.byTooltip('Undo').evaluate().isEmpty) {
      await tap(tester, find.byTooltip('Show library tools'));
    }
    await tap(tester, find.byTooltip('Undo'));
  }

  testWidgets(
    'Back reviews the overwrite once and closes only after a successful save',
    (tester) async {
      final requests = <LibrarySave>[];
      await start(
        tester,
        onCommit: (request) async {
          requests.add(request);
          return requests.length > 1;
        },
      );
      await tap(tester, row('source', 2));
      await tap(tester, row('destination', 0));
      expect(find.byType(AlertDialog), findsNothing);

      // Standalone Save still requires confirmation, and Cancel keeps the draft.
      await tap(tester, find.text('Save'));
      expect(find.text('Save local memories?'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(requests, isEmpty);

      for (var attempt = 1; attempt <= 2; attempt++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Save changes?'), findsOneWidget);
        expect(find.textContaining('Update #1 “Live”'), findsOneWidget);
        expect(
          find.textContaining('replace their stored presets'),
          findsOneWidget,
        );
        await tap(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Save'),
          ),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expect(requests, hasLength(attempt));
        expect(requests.last.index, 0);
        expect(requests.last.entries.first.name, 'Jazz 3');
        expect(closes, attempt - 1);
      }
    },
  );

  testWidgets('Undo restores an occupied slot before copying to another slot', (
    tester,
  ) async {
    await start(
      tester,
      rightBank: LibrarySource(
        title: 'Set',
        names: ['Empty preset', 'Empty preset'],
        originalNames: [null, null],
        authors: ['Guest', null],
        emptySlots: {1},
        presets: [
          {56: 63},
          {56: 63},
        ],
      ),
    );
    await tap(tester, row('source', 2));
    await tap(tester, row('destination', 0));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('1. Jazz 3'), findsOneWidget);
    await undo(tester);
    await tap(tester, row('source', 2));
    await tap(tester, row('destination', 1));
    expect(find.text('Replace'), findsNothing);
    expect(find.text('2. Jazz 3'), findsOneWidget);
    await tap(tester, find.text('Save'));
    expect(saved!.first.author, 'Guest');
    expect(saved!.last.source, same(source));
  });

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
      expect(find.byType(AlertDialog), findsNothing);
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

  LibrarySource snapshot(
    String title,
    List<Map<int, int>> raw, {
    bool native = true,
  }) => LibrarySource(
    title: title,
    names: List.generate(raw.length, (i) => '$title $i'),
    presets: [for (final fields in raw) sysexToCc(fields)],
    nativeValues: native ? raw : null,
  );

  testWidgets(
    'Compare exposes all eleven low bits, exact delay and modulation speed',
    (tester) async {
      const levels = [1, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57];
      // Both levels map to CC value 51 and 40%. The modulation bytes differ
      // only in rate. A field outside the preset controls is ignored.
      final left = {for (final id in levels) id: 102, 4: 106, 12: 74, 901: 0};
      final right = {for (final id in levels) id: 103, 4: 107, 12: 75, 901: 1};
      await start(
        tester,
        size: const Size(390, 760),
        leftBank: snapshot('Left', [left]),
        rightBank: snapshot('Right', [right]),
      );
      await tap(tester, find.byTooltip('Preset 1 actions'));
      await tap(tester, find.text('Compare'));
      for (final id in levels) {
        expect(
          find.text('${byCc[id]!.label}   40% (102/255) → 40% (103/255)'),
          findsOneWidget,
        );
      }
      expect(find.textContaining('595 ms → 600 ms'), findsOneWidget);
      expect(find.text('Mod speed   20 → 22'), findsOneWidget);
      expect(find.textContaining('Modulation type'), findsNothing);
      expect(find.textContaining('CC 901'), findsNothing);
    },
  );

  testWidgets('Compare follows copied native levels and modulation type', (
    tester,
  ) async {
    final a = {56: 126, 12: 64};
    final b = {56: 127, 12: 128};
    await start(
      tester,
      size: const Size(390, 760),
      leftBank: snapshot('Left', [a, b]),
      rightBank: snapshot('Right', [a, a]),
    );
    await tap(tester, find.byTooltip('Source'));
    await tap(tester, row('source', 1));
    await tap(tester, row('destination', 0));
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Compare'));
    expect(find.text('Gain   49% (126/255) → 50% (127/255)'), findsOneWidget);
    expect(find.textContaining('Flanger (32) → Phaser (64)'), findsOneWidget);
    expect(find.textContaining('Mod speed'), findsNothing);
  });

  testWidgets(
    'Compare uses common CC precision if one side lacks native values',
    (tester) async {
      await start(
        tester,
        size: const Size(390, 760),
        leftBank: snapshot('Left', [
          {56: 102, 57: 104},
        ]),
        rightBank: snapshot('Right', [
          {56: 103, 57: 106},
        ], native: false),
      );
      await tap(tester, find.byTooltip('Preset 1 actions'));
      await tap(tester, find.text('Compare'));
      expect(find.textContaining('Gain'), findsNothing);
      expect(find.text('Volume   52 → 53'), findsOneWidget);
    },
  );

  testWidgets('mobile tap to copy, compare, undo and search all 128 slots', (
    tester,
  ) async {
    await start(tester, size: const Size(320, 480), target: TargetPlatform.iOS);
    await tap(tester, find.byTooltip('Source'));
    await tap(tester, row('source', 1));
    await tap(tester, row('destination', 0));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('1. Jazz 2'), findsOneWidget);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Compare'));
    expect(find.textContaining('1 → 2'), findsOneWidget);
    // The copied slot differs by one native delay step at the same CC4.
    expect(find.textContaining('595 ms → 600 ms'), findsOneWidget);
    await tap(tester, find.text('Done'));
    await undo(tester);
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
    await tester.enterText(find.byType(TextFormField).first, 'Encore');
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

  testWidgets('credit-only Rename and Duplicate preserve a missing title', (
    tester,
  ) async {
    final bank = LibrarySource(
      title: 'Unlabelled',
      names: ['No name', 'Empty preset'],
      originalNames: [null, ''],
      authors: [null, ''],
      presets: [
        {56: 63},
        {56: 63},
      ],
      nativeValues: [
        {56: 126},
        {56: 127},
      ],
    );
    await start(tester, size: const Size(320, 350), rightBank: bank);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Rename'));
    final fields = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(fields.first).initialValue, '');
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
      isTrue,
    );
    await tester.ensureVisible(fields.last);
    await tester.enterText(fields.last, 'Artist');
    await tap(tester, find.text('Apply'));
    expect(find.text('1. No name - Artist'), findsOneWidget);
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Duplicate'));
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('Save'));
    for (final entry in saved!) {
      expect(entry.nameOverride, isNull);
      expect(entry.storedName, isNull);
      expect(entry.authorOverride, 'Artist');
      expect(entry.nativeValues, {56: 126});
      expect(entry.slot, 0);
    }
  });

  testWidgets(
    'Rename validates UTF-16 limits and Duplicate retains both edits',
    (tester) async {
      await start(tester);
      await tap(tester, find.byTooltip('Preset 1 actions'));
      await tap(tester, find.text('Rename'));
      final fields = find.byType(TextFormField);
      expect(
        tester.widget<TextFormField>(fields.last).initialValue,
        'Guest artist',
      );
      final name = '🎸' * 512;
      final author = 'a' * 1024;
      await tester.enterText(fields.first, '${name}x');
      await tester.enterText(fields.last, '${author}x');
      await tap(tester, find.text('Apply'));
      expect(find.textContaining('1,024 UTF-16 units'), findsNWidgets(2));
      await tester.enterText(fields.first, name);
      await tester.enterText(fields.last, author);
      await tap(tester, find.text('Apply'));
      await tap(tester, find.byTooltip('Preset 1 actions'));
      await tap(tester, find.text('Duplicate'));
      expect(find.byType(AlertDialog), findsNothing);
      await tap(tester, find.text('Save'));
      expect(saved!.first.name, name);
      expect(saved![1].name, '${'🎸' * 508}… - Copy');
      expect(saved![1].name.length, 1024);
      expect(saved![1].authorOverride, author);
      expect(saved![1].source, same(saved!.first.source));
    },
  );

  testWidgets('clearing a credit leaves the name unchanged and is undoable', (
    tester,
  ) async {
    await start(tester, size: const Size(390, 700));
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Rename'));
    await tester.enterText(find.byType(TextFormField).last, '');
    await tap(tester, find.text('Apply'));
    expect(find.text('1. Live 1'), findsOneWidget);
    await undo(tester);
    expect(find.text('1. Live 1 - Guest artist'), findsOneWidget);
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
      expect(find.byType(AlertDialog), findsNothing);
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
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('Choose source…'));
    await tap(
      tester,
      find.widgetWithText(CheckedPopupMenuItem<LibrarySource>, 'Live'),
    );
    await tap(tester, row('source', 0));
    await tap(tester, row('destination', 7));
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('Save'));
    expect(saved![4].source?.index, 1);
    expect(saved![4].slot, 2);
    expect(saved![7].source?.index, isNull);
    expect(saved![7].slot, 0);
    expect(saved![7].label, 'Live 1 - Guest artist');
    expect(saved![7].name, 'Live 1');
  });

  testWidgets(
    'Duplicate, Empty and Delete apply immediately and undo independently',
    (tester) async {
      await start(tester);
      Future<void> action(String text) async {
        await tap(tester, find.byTooltip('Preset 2 actions'));
        await tap(tester, find.text(text));
      }

      await action('Duplicate');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('3. Live 2 - Copy'), findsOneWidget);
      await action('Empty');
      expect(find.text('2. Empty preset'), findsOneWidget);
      await action('Delete');
      expect(find.text('2. Live 2 - Copy'), findsOneWidget);
      await undo(tester);
      expect(find.text('2. Empty preset'), findsOneWidget);
      await undo(tester);
      expect(find.text('2. Live 2'), findsOneWidget);
      await undo(tester);
      expect(find.text('3. Live 3'), findsOneWidget);
      await action('Duplicate');
      await action('Empty');
      await action('Delete');
      await tap(tester, find.text('Save'));
      expect(saved![1].name, 'Live 2 - Copy');
      expect(saved![2].name, 'Live 3');
      expect(saved!.last.source, isNull);
    },
  );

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
      expect(find.byType(AlertDialog), findsNothing);
      await choose('Jazz');
      await tap(tester, find.text('Choose source…'));
      await tap(
        tester,
        find.widgetWithText(CheckedPopupMenuItem<LibrarySource>, 'Live'),
      );
      await tap(tester, row('source', 5));
      await tap(tester, row('destination', 1));
      expect(find.byType(AlertDialog), findsNothing);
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

  testWidgets('Save As reserves space for the suffix on a full title', (
    tester,
  ) async {
    final saves = <LibrarySave>[];
    await start(
      tester,
      title: '🎸' * 512,
      size: const Size(320, 480),
      onCommit: (save) async {
        saves.add(save);
        return true;
      },
    );
    await tap(tester, find.byTooltip('Save As'));
    await tap(tester, find.text('Apply'));
    expect(saves.single.title, '${'🎸' * 509}… (1)');
  });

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

  testWidgets('Undo restores a renamed blank displaced by insert', (
    tester,
  ) async {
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
    await tap(tester, find.text('Apply'));
    await tap(tester, find.byTooltip('Show library tools'));
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Rename'));
    await tester.enterText(find.byType(TextFormField).first, 'Final Song');
    await tap(tester, find.text('Apply'));
    await tap(tester, find.byTooltip('Preset 1 actions'));
    await tap(tester, find.text('Move to…'));
    await tester.enterText(find.byType(TextFormField), '128');
    await tap(tester, find.text('Apply'));
    await tap(tester, find.byTooltip('Preset 2 actions'));
    await tap(tester, find.text('Insert above'));
    expect(find.byType(AlertDialog), findsNothing);
    await undo(tester);
    await tap(tester, find.text('Save'));
    expect(saves.single.entries.last.name, 'Final Song');
    expect(saves.single.entries.first.isPlaceholder, isTrue);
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
