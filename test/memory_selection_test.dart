import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/memories.dart';

/// Run real temporary storage in the I/O zone, with an optional failed write.
class _TestCatalog extends Catalog {
  _TestCatalog(Directory root) : super(root: root);
  late Zone io;
  int? failAt;
  final attempted = <Memory>[];

  @override
  Future<void> archive(int position) async {
    attempted.add(refAt(position).memory);
    if (attempted.length == failAt) throw StateError('Storage full');
    await io.run(() => super.archive(position));
  }
}

void main() {
  late _TestCatalog catalog;
  late Memory active, first, second;
  late List<List<Memory>> exports;
  late bool acceptExport;

  Future<void> press(WidgetTester t, String label) async {
    await t.tap(find.text(label));
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final root = Directory.systemTemp.createTempSync('om40-selection-');
    addTearDown(() => root.deleteSync(recursive: true));
    catalog = _TestCatalog(root);
    addTearDown(catalog.dispose);
    exports = [];
    acceptExport = false;
    await t.runAsync(() async {
      catalog.io = Zone.current;
      await catalog.open();
      active = catalog.current;
      first = Memory(emptyLibrary('First'));
      second = Memory(emptyLibrary('Second'));
      await catalog.add(first, activate: false);
      await catalog.add(second, activate: false);
      await catalog.add(
        Memory(emptyLibrary('Backup'), backup: true),
        activate: false,
      );
      await catalog.add(
        Memory(emptyLibrary('Locked').copyWith(readOnly: true)),
        activate: false,
      );
    });
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => Memories(
                    catalog: catalog,
                    appMemory: active,
                    appSlot: 5,
                    onExportSelection: (_, rows) async {
                      exports.add(rows);
                      return acceptExport;
                    },
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await press(t, 'Open');
    await press(t, 'Select');
  }

  bool enabled(WidgetTester t, String action) =>
      t
          .widget<TextButton>(
            find.ancestor(
              of: find.text(action),
              matching: find.bySubtype<TextButton>(),
            ),
          )
          .onPressed !=
      null;

  Future<void> waitFor(WidgetTester t, Finder target) async {
    for (var i = 0; i < 150 && target.evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(target, findsOneWidget);
  }

  testWidgets(
    'narrow selection supports cancelled and completed exports across reorders',
    (t) async {
      await open(t);
      expect(enabled(t, 'Export'), isFalse);
      await press(t, 'First');
      await press(t, 'Export');
      expect(exports.single, [first]);
      expect(find.text('1 selected'), findsOneWidget);
      await press(t, 'Second');
      await t.runAsync(() => catalog.reorder(2, 0));
      await t.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      acceptExport = true;
      await press(t, 'Export');
      expect(exports.last, [second, first]);
      expect(catalog.current, same(active));
      expect(find.text('Select'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'active and protected memories are export only, Cancel and Back keep Library open',
    (t) async {
      await open(t);
      await press(t, 'First');
      for (final name in [active.library.name, 'Backup', 'Locked']) {
        await press(t, name);
        expect(enabled(t, 'Delete'), isFalse);
        expect(enabled(t, 'Export'), isTrue);
        await press(t, name);
        expect(enabled(t, 'Delete'), isTrue);
      }
      await press(t, 'Cancel');
      await press(t, 'Select');
      expect(find.text('0 selected'), findsOneWidget);
      await press(t, 'Second');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Select'), findsOneWidget);
      expect(catalog.current, same(active));
      expect(catalog.attempted, isEmpty);
    },
  );

  testWidgets(
    'delete checks reviewed revisions before writing, even for unchanged titles',
    (t) async {
      await open(t);
      await press(t, 'First');
      await press(t, 'Second');
      await press(t, 'Delete');
      expect(find.text('Delete 2 memories?'), findsOneWidget);
      expect(find.textContaining('2. First\n3. Second'), findsOneWidget);
      await t.runAsync(() => catalog.renameMemory(catalog.refAt(2), 'Second'));
      await t.pumpAndSettle();
      await press(t, 'Delete 2');
      expect(catalog.attempted, isEmpty);
      expect(find.textContaining('Deleted 0 of 2'), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);
      expect(catalog.current, same(active));
    },
  );

  testWidgets(
    'partial delete keeps only remaining selections and retries the correct row',
    (t) async {
      await open(t);
      await press(t, 'First');
      await press(t, 'Second');
      await press(t, 'Delete');
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      );
      await t.pumpAndSettle();
      expect(catalog.attempted, isEmpty);
      await press(t, 'Delete');
      await t.runAsync(() => catalog.reorder(2, 0));
      await t.pumpAndSettle();
      catalog.failAt = 2;
      await press(t, 'Delete 2');
      await waitFor(t, find.textContaining('Deleted 1 of 2'));
      expect(catalog.attempted, [first, second]);
      expect(find.text('1 selected'), findsOneWidget);
      expect(catalog.current, same(active));
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await press(t, 'Delete');
      await press(t, 'Delete 1');
      await waitFor(t, find.text('Select'));
      expect(catalog.attempted, [first, second, second]);
      expect(catalog.current, same(active));
      expect(catalog.items.where((m) => m.backup).map((m) => m.library.name), [
        'Backup',
        'Deleted • First',
        'Deleted • Second',
      ]);
    },
  );
}
