import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/storage.dart';
import 'package:openmeister40/ui/memories.dart';
import 'package:material_ui/material_ui.dart';

/// Keep widget tests synchronous. Exercise actual disk persistence separately.
class _DragCatalog extends Catalog {
  @override
  final items = [
    for (final name in ['One', 'Two', 'Three']) Memory(emptyLibrary(name)),
  ];
  late final _active = items.first;
  @override
  int get index => items.indexOf(_active);

  @override
  Future<void> reorder(int from, int to) async {
    items.insert(to, items.removeAt(from));
    notifyListeners();
  }
}

List<String> names(Catalog catalog) => [
  for (final row in catalog.items) row.library.name,
];

void main() {
  group('Memory catalog', () {
    late Directory root;
    late Catalog catalog;

    Future<Catalog> reopen() async {
      final next = Catalog(root: root);
      await next.open();
      addTearDown(next.dispose);
      return next;
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('openmeister40-catalog-');
      addTearDown(() => root.delete(recursive: true));
      catalog = await reopen();
    });

    test(
      'file imports disambiguate names without changing the active bank',
      () async {
        final active = catalog.current;
        final input = Memory(emptyLibrary('Solo').copyWith(readOnly: true));
        await catalog.addImported(input, activate: false);
        final imported = await Future.wait([
          catalog.addImported(input, activate: false),
          catalog.addImported(input, activate: false),
        ]);
        expect(imported.map((m) => m.library.name), ['Solo (1)', 'Solo (2)']);
        expect(input.library.name, 'Solo');
        expect(catalog.current, same(active));
        final next = await reopen();
        expect(names(next), ['My presets', 'Solo', 'Solo (1)', 'Solo (2)']);
        expect(next.items.skip(1).every((m) => m.library.readOnly), isTrue);
      },
    );

    test(
      'order and selection survive imports, restarts and duplicate titles',
      () async {
        final first = catalog.current;
        await catalog.add(Memory(emptyLibrary('Twin')), activate: false);
        await catalog.add(
          Memory(emptyLibrary('Twin'), backup: true),
          activate: false,
        );
        final storage = LocalStore('memories', root: root);
        final before = await storage.readAll();
        await catalog.reorder(2, 0);
        final after = await storage.readAll();
        expect(after..remove('order'), before);
        expect(catalog.current, same(first));
        expect(catalog.index, 1);
        await catalog.add(Memory(emptyLibrary('Late')), activate: false);
        final next = await reopen();
        expect(names(next), ['Twin', 'My presets', 'Twin', 'Late']);
        expect(next.items.first.backup, isTrue);
        expect(next.index, 1);
        await next.reorder(0, 3);
        expect(names(await reopen()), ['My presets', 'Twin', 'Late', 'Twin']);
      },
    );

    test(
      'a stale window cannot replace another window’s memory order',
      () async {
        await catalog.add(Memory(emptyLibrary('Second')));
        final stale = await reopen();
        await catalog.reorder(1, 0);
        await expectLater(stale.reorder(0, 1), throwsStateError);
        expect(names(stale), ['My presets', 'Second']);
        final second = await reopen();
        await catalog.reorder(0, 1);
        await expectLater(second.reorder(0, 1), throwsStateError);
        expect(names(await reopen()), ['My presets', 'Second']);
      },
    );

    test('archive protects recovery data and rejects stale edits', () async {
      final tone = emptyPreset().copyWith(name: 'Encore', author: 'Guest');
      await catalog.store(127, tone);
      await catalog.add(Memory(emptyLibrary('Set 2')), activate: false);
      await catalog.reorder(0, 1);
      final stale = await reopen();
      await catalog.archive(1);
      expect(catalog.library.name, 'Set 2');
      await expectLater(stale.store(0, tone), throwsStateError);
      final next = await reopen();
      expect(names(next), ['Set 2', 'Deleted • My presets']);
      expect(next.items.last.backup, isTrue);
      expect(next.items.last.library.presets.last.author, 'Guest');
      expect(next.items.last.library.presets.last.name, 'Encore');
      await expectLater(next.archive(1), throwsStateError);
      await next.select(1);
      await expectLater(next.store(0, tone), throwsStateError);
    });

    test(
      'archiving the last writable memory creates an editable replacement',
      () async {
        await catalog.add(
          Memory(emptyLibrary('Protected').copyWith(readOnly: true)),
          activate: false,
        );
        await expectLater(catalog.archive(1), throwsStateError);
        await catalog.archive(0);
        final next = await reopen();
        expect(next.locked, isFalse);
        expect(next.items.where((row) => row.backup), hasLength(1));
        expect(next.library.presets, hasLength(128));
      },
    );

    test('corrupt order metadata leaves all memories accessible', () async {
      await catalog.add(Memory(emptyLibrary('Second')));
      await LocalStore('memories', root: root).put('order', 'malformed');
      final next = await reopen();
      expect(next.warnings, hasLength(1));
      expect(names(next), ['My presets', 'Second']);
      await next.reorder(1, 0);
      expect(names(await reopen()), ['Second', 'My presets']);
    });
  });

  testWidgets('Duplicate suggests an encodable title for a full-length name', (
    tester,
  ) async {
    final title = 'x' * 1024;
    final root = Directory.systemTemp.createTempSync('om40-duplicate-');
    addTearDown(() => root.deleteSync(recursive: true));
    final catalog = Catalog(root: root);
    addTearDown(catalog.dispose);
    await tester.runAsync(() async {
      await catalog.open();
      await catalog.add(Memory(emptyLibrary(title)));
    });
    await tester.pumpWidget(MaterialApp(home: Memories(catalog: catalog)));
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    final input = tester.widget<TextFormField>(find.byType(TextFormField));
    expect(input.initialValue, '${'x' * 1019}… (1)');
    expect(
      catalog.library.copyWith(name: input.initialValue).encode(),
      isNotEmpty,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(catalog.library.name, title);
  });

  testWidgets('dragging a memory calls reorder with its final index', (
    tester,
  ) async {
    final catalog = _DragCatalog();
    addTearDown(catalog.dispose);
    await tester.pumpWidget(MaterialApp(home: Memories(catalog: catalog)));
    final start = tester.getCenter(find.byTooltip('Drag to reorder One'));
    final end = tester.getCenter(find.byTooltip('Drag to reorder Three'));
    // Move completely below the last row so the insertion point is
    // unambiguously after it even while earlier items are animating.
    await tester.timedDragFrom(
      start,
      end - start + const Offset(0, 85),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    expect(names(catalog), ['Two', 'Three', 'One']);
    expect(catalog.index, 2);
  });
}
