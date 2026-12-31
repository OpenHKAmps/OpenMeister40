import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/text_bank.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/memories.dart';
import 'package:openmeister40/ui/remote.dart';

import 'support/fake_midi_driver.dart';

/// Hold exactly one catalog operation, then use ordinary file storage.
class _Gate extends Catalog {
  _Gate(Directory root) : super(root: root);
  late Zone io;
  Completer<void>? opening, moving;
  bool started = false;
  bool finished = false;
  Future<void> _hold(Completer<void>? gate, Future<void> Function() job) async {
    if (gate == null) return io.run(job);
    started = true;
    await gate.future;
    await io.run(job);
    finished = true;
  }

  @override
  Future<void> select(int position) =>
      _hold(opening, () => super.select(position));
  @override
  Future<void> reorder(int from, int to) =>
      _hold(moving, () => super.reorder(from, to));
  @override
  Future<void> save(Gm40Library updated) => io.run(() => super.save(updated));
  @override
  Future<void> archive(int position) => io.run(() => super.archive(position));
}

void main() {
  late Directory root;
  late _Gate catalog;
  late Workstation studio;

  Future<void> build(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => t.binding.setSurfaceSize(null));
    root = Directory.systemTemp.createTempSync('om40-interleave-');
    addTearDown(() => root.deleteSync(recursive: true));
    catalog = _Gate(root);
    addTearDown(catalog.dispose);
    await t.runAsync(() async {
      catalog.io = Zone.current;
      await catalog.open();
      await catalog.store(7, emptyPreset().copyWith(name: 'Eight'));
      await catalog.store(0, emptyPreset().copyWith(name: 'One'));
      await catalog.add(Memory(emptyLibrary('Bank B')));
      await catalog.store(0, emptyPreset().copyWith(name: 'B-tone'));
      await catalog.select(0);
    });
    studio = Workstation(
      catalog,
      MidiTransport(driver: FakeMidiDriver()),
      root: root,
    );
    await t.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    await t.pumpAndSettle();
  }

  Future<void> settleIO(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    expect(
      done(),
      isTrue,
      reason: 'Expected temporary disk operation to finish',
    );
    await t.pumpAndSettle();
  }

  Future<void> library(WidgetTester t) async {
    t.widget<AmpEditor>(find.byType(AmpEditor)).onAction(EditorAction.library);
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, Finder target) async {
    await t.tap(target);
    await t.pumpAndSettle();
  }

  for (final action in ['Rename', 'Delete']) {
    testWidgets(
      'A delayed reorder keeps $action bound to its original memory',
      (t) async {
        await build(t);
        await library(t);
        final ready = catalog.moving = Completer<void>();
        await press(t, find.byIcon(Icons.more_horiz).first);
        await press(t, find.text('Move down'));
        expect(catalog.started, isTrue);
        await press(t, find.byIcon(Icons.more_horiz).first);
        await press(t, find.text(action));
        expect(find.byType(AlertDialog), findsOneWidget);
        ready.complete();
        await settleIO(t, () => catalog.finished);
        expect(catalog.items.first.library.name, 'Bank B');

        final rename = action == 'Rename';
        if (rename) await t.enterText(find.byType(TextFormField), 'New A');
        await press(t, find.text(rename ? 'Save' : 'Delete'));
        final title = rename ? 'New A' : 'Deleted • My presets';
        await settleIO(
          t,
          () =>
              catalog.items.length == 2 &&
              catalog.items.last.library.name == title,
        );
        final reopened = Catalog(root: root);
        addTearDown(reopened.dispose);
        await t.runAsync(reopened.open);
        expect(reopened.items.map((r) => r.library.name), ['Bank B', title]);
        expect(reopened.items.map((r) => r.library.presets.first.name), [
          'B-tone',
          'One',
        ]);
        expect(reopened.items.last.backup, !rename);
      },
    );
  }

  for (final active in [true, false]) {
    testWidgets(
      'Renaming the ${active ? "active" : "other"} memory keeps APP edits',
      (t) async {
        await build(t);
        studio.recall(7);
        studio.edit(56, 99);
        final undo = studio.app.toneRevert!;
        await library(t);
        final index = active ? 0 : 1;
        await press(t, find.byIcon(Icons.more_horiz).at(index));
        await press(t, find.text('Rename'));
        await t.enterText(find.byType(TextFormField), 'New name');
        await press(t, find.text('Save'));
        await settleIO(
          t,
          () =>
              catalog.items[index].library.name == 'New name' &&
              catalog.index == 0,
        );
        await t.pageBack();
        await t.pumpAndSettle();
        expect(find.byType(Memories), findsNothing);
        expect(studio.app.slot, 7);
        expect(studio.app.values[56], 99);
        await studio.app.revertTone(undo);
        expect(studio.app.values[56], isNot(99));
        final reopened = Catalog(root: root);
        addTearDown(reopened.dispose);
        await t.runAsync(reopened.open);
        expect(reopened.index, 0);
        expect(reopened.items[index].library.name, 'New name');
      },
    );
  }

  testWidgets('Going back during Open keeps the catalog and editor together', (
    t,
  ) async {
    await build(t);
    studio.edit(56, 99);
    await library(t);
    final ready = catalog.opening = Completer<void>();
    await t.tap(find.text('Bank B'));
    await t.pumpAndSettle();
    expect(catalog.started, isTrue);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byType(Memories), findsOneWidget);
    ready.complete();
    await settleIO(t, () => catalog.finished);

    expect(find.byType(Memories), findsNothing);
    expect(catalog.library.name, 'Bank B');
    expect(studio.preset.name, 'B-tone');
    expect(studio.app.values[56], isNot(99));
  });

  testWidgets('Single preset export uses the APP slot only for its own bank', (
    t,
  ) async {
    await build(t);
    studio.recall(7);
    await t.pumpAndSettle();
    expect(studio.preset.name, 'Eight');
    const channel = MethodChannel('plugins.flutter.io/file_selector');
    late File file;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getSavePath');
      return file.path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await library(t);
    for (final (bank, slot, name) in [(0, 8, 'Eight'), (1, 1, 'B-tone')]) {
      file = File('${root.path}/bank-$bank.gmp');
      await press(t, find.byIcon(Icons.more_horiz).at(bank));
      expect(find.text('Saved slot $slot'), findsOneWidget);
      await t.tap(find.text('Export preset .gmp'));
      // A file may already contain bytes before saveTo finishes closing it.
      await settleIO(t, () {
        final menu = t.widget<PopupMenuButton<String>>(
          find.byType(PopupMenuButton<String>).at(bank),
        );
        return menu.enabled && file.existsSync() && file.lengthSync() > 0;
      });
      expect(TextBank.decodePreset(file.readAsBytesSync()).name, name);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
