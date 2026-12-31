import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/memories.dart';
import 'package:openmeister40/ui/legacy_import_dialog.dart';

void main() {
  testWidgets(
    'Legacy folder action stays hidden outside macOS and Linux',
    (tester) async {
      expect(showLegacyImport, isFalse);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.fuchsia,
    }),
  );

  const channel = MethodChannel('plugins.flutter.io/file_selector');
  testWidgets(
    'Earlier libraries require a folder and keep the active bank',
    (tester) async {
      late Directory root;
      late Catalog current;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('library-40-');
        final old = Catalog(root: root);
        await old.open();
        await old.save(old.library.copyWith(name: 'Old rig'));
        old.dispose();
        current = Catalog(root: Directory('${root.path}/current'));
        await current.open();
      });
      addTearDown(() async {
        current.dispose();
        await root.delete(recursive: true);
      });
      final active = current.library;
      var picks = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'getDirectoryPath');
        expect(call.arguments['initialDirectory'], isNull);
        return ++picks == 1 ? null : '${root.path}/memories';
      });
      await tester.pumpWidget(MaterialApp(home: Memories(catalog: current)));
      await tester.tap(find.byTooltip('Import earlier libraries'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('org.glasshead.glasshead/memories'),
        findsOneWidget,
      );
      expect(picks, 0);
      final choose = find.widgetWithText(FilledButton, 'Choose folder');
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(current.items, hasLength(1));

      // Await the button callback in the real IO zone for the synthetic folder.
      await tester.runAsync(() async {
        final callback = tester.widget<FilledButton>(choose).onPressed!;
        await (callback as Future<void> Function())();
      });
      await tester.pumpAndSettle();
      expect(picks, 2);
      expect(find.textContaining('Imported 1'), findsOneWidget);
      expect(find.textContaining('Transfer journals'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Done'));
      await tester.pumpAndSettle();
      expect(current.library, same(active));
      expect(current.items, hasLength(2));
      expect(find.text('Old rig'), findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );
}
