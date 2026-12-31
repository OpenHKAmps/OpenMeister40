import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/app_version.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/remote.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory root;
  late Workstation studio;
  late bool ownedByRemote;
  Future<Catalog> reopen() async {
    final catalog = Catalog(root: root);
    await catalog.open();
    return catalog;
  }

  setUp(() async {
    ownedByRemote = false;
    root = await Directory.systemTemp.createTemp('openmeister40-');
    studio = Workstation(await reopen(), MidiTransport());
  });
  tearDown(() async {
    if (!ownedByRemote) studio.dispose();
    await root.delete(recursive: true);
  });

  test(
    'APP Store persists carried native EQ even with identical CC values',
    () async {
      final source = {...studio.app.rawValues, 24: 100, 25: 215};
      final target = {
        ...studio.catalog.library.presets[1].toSysex(),
        24: 101,
        25: 214,
      };
      await studio.catalog.store(0, Gm40Preset.fromSysex(source));
      await studio.catalog.store(
        1,
        Gm40Preset.fromSysex(target, name: 'Target'),
      );
      studio.recall(0);
      studio.globalEq = true;
      studio.recall(1);
      final expected = {...target, 24: 100, 25: 215};
      expect(studio.app.rawValues, expected);
      expect(studio.changed, isEmpty);
      studio.globalEq = false;
      expect(studio.changed, {24, 25});
      studio.globalEq = true;
      await studio.store(1);
      studio.globalEq = false;
      final saved = await reopen();
      addTearDown(saved.dispose);
      expect(saved.library.presets[1].name, 'Target');
      expect(saved.library.presets[1].toSysex(), expected);
    },
  );

  test('new APP slots keep fallback labels out of archived titles', () async {
    final slot = studio.preset;
    expect(slot.name, isNull);
    expect(slot.author, isNull);
    expect(slot.displayName, 'Empty preset');
    expect(slot.delayMs, 51);
    expect(studio.app.rawValues, slot.toSysex());
    expect(studio.app.rawValues[56], 127);
    expect(studio.app.values[54], 0);
    studio.editNativeLevel(56, 126);
    expect(studio.changed, {56});
    await studio.store(1);
    final saved = await reopen();
    addTearDown(saved.dispose);
    final library = saved.library;
    expect(library.presets.first.displayName, 'Empty preset');
    expect(library.presets[1].name, isNull);
    expect(library.presets[1].displayName, 'No name');
    expect(library.presets[1].toSysex()[56], 126);
    expect(
      library.presets[1].copyWith(name: 'Empty preset').displayName,
      'Empty preset',
    );
  });

  for (final useSimulator in [false, true]) {
    final mode = useSimulator ? 'Simulator' : 'APP';
    test(
      '$mode keeps the first level step when its CC projection is zero',
      () async {
        if (useSimulator) await studio.switchConnection(true);
        final editor = studio.buffer;
        for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
          studio.editNativeLevel(level, 0);
          studio.edit(toggle, 0);
          studio.editNativeLevel(level, 1);
          expect(editor.values[level], 0);
          expect(editor.rawValues[level], 1);
          expect(editor.values[toggle], 127);
        }
        await studio.store(1);
        studio.recall(0);
        studio.recall(1);
        for (final level in [1, 28, 29]) {
          expect(editor.rawValues[level], 1);
        }
      },
    );
    test(
      '$mode stores exact modulation rates and ignores CC26 aliases',
      () async {
        if (useSimulator) await studio.switchConnection(true);
        final editor = studio.buffer;
        final before = editor.rawValues[12]!;
        final bypass = editor.values[52];
        final depth = editor.rawValues[1];
        studio.edit(26, editor.values[26]! ^ 1);
        expect(studio.changed, isEmpty);
        expect(editor.toneRevert, isNull);
        final type = (before ~/ 64 + 1) % 4;
        final rate = (before % 64) ^ 1;
        studio.edit(26, modulationRateControl(rate));
        studio.edit(12, type * 32);
        final expected = type * 64 + rate;
        expect(editor.rawValues[12], expected);
        expect(editor.values[52], bypass);
        expect(editor.rawValues[1], depth);
        studio.arm();
        await studio.store(1);
        studio.recall(0);
        studio.recall(1);
        expect(editor.rawValues[12], expected);
        expect(editor.values[26], modulationRateControl(rate));
        if (!useSimulator) {
          final saved = await reopen();
          addTearDown(saved.dispose);
          expect(saved.library.presets[1].toSysex()[12], expected);
        }
      },
    );

    test('$mode edits, reverts and stores the low bit of Delay Time', () async {
      if (useSimulator) await studio.switchConnection(true);
      final editor = studio.buffer;
      final original = {...editor.rawValues, 4: 106, 28: 137};
      editor.loadRaw(original);
      final bypass = editor.values[53];
      studio.arm();
      studio.editDelayTime(107);
      expect(studio.storing, isFalse);
      expect(editor.values[4], 53);
      expect(editor.values[53], bypass);
      expect(editor.rawValues, {...original, 4: 107});
      expect(editor.toneRevert!.controls, [4]);
      expect(editor.toneRevert!.preview, contains('600 ms → 595 ms'));
      await editor.revertTone(editor.toneRevert!);
      expect(editor.rawValues, original);
      await editor.revertTone(editor.toneRevert!);
      expect(editor.rawValues[4], 107);
      if (useSimulator) {
        await editor.refresh();
        expect(editor.rawValues[4], 107);
      }
      studio.edit(27, 37);
      studio.arm();
      await studio.store(1);
      studio.recall(0);
      studio.recall(1);
      expect(studio.buffer.rawValues[4], 107);
      if (!useSimulator) {
        final saved = await reopen();
        addTearDown(saved.dispose);
        expect(saved.library.presets[1].toSysex()[4], 107);
      }
    });

    test(
      '$mode Store recalls bypassed effects at zero and retains active levels',
      () async {
        if (useSimulator) await studio.switchConnection(true);
        final editor = studio.buffer;
        final raw = {
          ...editor.rawValues,
          1: 1,
          28: 137,
          29: 253,
          4: 99,
          12: 127,
          27: 101,
        };
        for (var mask = 0; mask < 8; mask++) {
          editor.loadRaw(raw);
          final expected = {...raw};
          for (final (level, toggle, bit) in [
            (1, 52, 1),
            (28, 53, 2),
            (29, 54, 4),
          ]) {
            if (mask & bit == 0) continue;
            studio.edit(toggle, 0);
            expected[level] = 0;
          }
          studio.arm();
          expect(
            editor.rawValues,
            raw,
            reason: 'Arming must retain the audible draft',
          );
          await studio.store(mask + 1);
          studio.recall(0);
          studio.recall(mask + 1);
          expect(editor.rawValues, expected, reason: 'bypass mask $mask');
          for (final (toggle, bit) in [(52, 1), (53, 2), (54, 4)]) {
            expect(editor.values[toggle], mask & bit == 0 ? 127 : 0);
          }
          if (!useSimulator) {
            final saved = await reopen();
            addTearDown(saved.dispose);
            expect(saved.library.presets[mask + 1].toSysex(), expected);
          }
        }
      },
    );

    test(
      '$mode Compare copies the saved preset despite a bypassed draft',
      () async {
        if (useSimulator) await studio.switchConnection(true);
        studio.buffer.loadRaw({...studio.buffer.rawValues, 29: 139});
        await studio.store(1);
        final original = studio.buffer.rawValues;
        studio.edit(54, 0);
        studio.compare();
        studio.arm();
        await studio.store(2);
        expect(studio.buffer.rawValues, original);
        studio.recall(1);
        expect(studio.buffer.rawValues, original);
      },
    );

    test(
      '$mode keeps exact native EQ and independent Power Soak across presets',
      () async {
        if (useSimulator) await studio.switchConnection(true);
        final editor = studio.buffer;
        final target = useSimulator
            ? editor.rawBank[1]!
            : studio.catalog.library.presets[1].toSysex();
        final soak = target[30] == 62 ? 93 : 62;
        final bank = editor.bankDump;
        studio.globalEq = true;
        studio.globalSoak = true;
        // Exercise the low bit of every native setting, including adjacent
        // positions that look identical at seven-bit controller resolution.
        for (var native = 0; native <= 255; native++) {
          final source = {
            ...editor.rawValues,
            24: native,
            25: 255 - native,
            30: soak,
          };
          editor.loadRaw(source);
          studio.recall(1);
          expect(editor.rawValues, {
            ...target,
            24: native,
            25: 255 - native,
            30: soak,
          });
          expect(editor.values[24], native >> 1);
          expect(editor.values[25], (255 - native) >> 1);
        }
        editor.loadRaw({...editor.rawValues, 24: 103, 25: 212, 30: soak});
        studio.recall(1);
        final held = editor.rawValues;
        expect(studio.changed.intersection({24, 25, 30}), isEmpty);
        studio.globalSoak = false;
        expect(studio.changed.intersection({24, 25, 30}), {30});
        studio.globalSoak = true;
        await editor.revertTone(editor.toneRevert!);
        expect(editor.rawValues, target);
        await editor.revertTone(editor.toneRevert!);
        expect(editor.rawValues, held);
        if (useSimulator) {
          await editor.refresh();
          expect(editor.rawValues, held);
          expect(editor.bankDump, bank);
        }
        studio.globalEq = false;
        studio.recall(1);
        expect(editor.rawValues, {...target, 30: soak});
        studio.globalSoak = false;
        studio.recall(1);
        expect(editor.rawValues, target);
      },
    );
  }

  test('compare distinguishes low-bit tone changes and packed type/rate', () {
    final baseline = studio.rawValues;
    final edited = {
      ...baseline,
      for (final id in [4, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57])
        id: baseline[id]! ^ 1,
    };
    studio.app.loadRaw(edited);
    expect(studio.values[56], studio.preset.values[56]);
    expect(studio.changed, {4, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57});
    studio.compare();
    expect(studio.rawValues, baseline);
    expect(studio.changed, contains(56));
    studio.compare();
    expect(studio.rawValues, edited);
    for (final (difference, ids) in [
      (1, {26}),
      (64, {12}),
      (65, {12, 26}),
    ]) {
      studio.app.loadRaw({...baseline, 12: baseline[12]! ^ difference});
      expect(studio.changed, ids);
    }
    studio.app.loadRaw(baseline);
    expect(studio.changed, isEmpty);
  });

  test(
    'compare, rename, Store As, backup and restart isolate drafts',
    () async {
      final starting = studio.values[56];
      studio.edit(56, 118);
      await studio.rename(name: 'Rêve', author: 'テスト');
      studio.compare();
      expect(studio.values[56], starting);
      studio.compare();
      expect(studio.values[56], 118);
      studio.arm();
      await studio.store(127);
      await studio.backup();
      final catalog = await reopen();
      expect(catalog.library.activePresetNumber, 127);
      expect(catalog.library.presets.first.values[56], starting);
      expect(catalog.library.presets.last.values[56], 118);
      expect(catalog.library.presets.last.name, 'Rêve');
      expect(catalog.library.presets.last.author, 'テスト');
      await catalog.select(1);
      await expectLater(catalog.store(0, emptyPreset()), throwsStateError);
    },
  );

  test(
    'repeated APP backups replace all generated timestamp suffixes',
    () async {
      const base = 'Encore • 2026-01-01';
      const old =
          '$base • 2026-01-02T12:30:00.001 • 2026-01-03T13:00:00.123456';
      final catalog = studio.catalog;
      await catalog.add(Memory(emptyLibrary(old), backup: true));
      for (var i = 0; i < 2; i++) {
        await studio.backup();
        await catalog.select(catalog.items.length - 1);
        expect(catalog.current.backup, isTrue);
        final name = catalog.library.name;
        expect(name, startsWith('$base • '));
        expect(DateTime.tryParse(name.substring(base.length + 3)), isNotNull);
      }
      expect((await reopen()).items[1].library.name, old);
    },
  );

  for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
    test('APP level $level enables its own effect and zero bypasses it', () {
      studio.edit(toggle, 0);
      studio.edit(level, 77);
      expect(studio.values[toggle], 127);
      studio.edit(toggle, 0);
      expect(studio.values[level], 77);
      studio.edit(level, 77);
      expect(studio.values[toggle], 0);
      studio.edit(level, 76);
      expect(studio.values[toggle], 127);
      studio.edit(level, 0);
      expect(studio.values[toggle], 0);
    });
  }

  test(
    'copying an older capture cannot promote it to comparison baseline',
    () async {
      await studio.switchConnection(true);
      studio.edit(56, 90);
      await studio.store(0);
      await studio.backup();
      studio.edit(56, 0);
      await studio.store(0);
      await studio.backup();
      await studio.catalog.select(1);
      studio.openLibrary();
      await studio.backup();

      final catalog = await reopen();
      addTearDown(catalog.dispose);
      expect(catalog.items[1].capture?.route, 'Simulator');
      expect(catalog.items[2].capture?.route, 'Simulator');
      expect(catalog.items.last.capture, isNull);
      expect(catalog.items.last.dump, catalog.items[1].dump);
      final reopened = Workstation(catalog, MidiTransport());
      addTearDown(reopened.dispose);
      await reopened.switchConnection(true);
      expect(reopened.previous, isNull);
    },
  );

  test(
    'accepting AMP drift leaves a dirty APP buffer and undo intact',
    () async {
      studio.edit(56, 99);
      await studio.switchConnection(true);
      studio.edit(56, 90);
      await studio.store(0);
      await studio.backup();
      await studio.switchConnection(true);
      expect(studio.previous, isNotNull);
      await studio.resolveDrift();
      expect(studio.catalog.library.presets.first.values[56], 0);
      expect(studio.app.values[56], 99);
      expect(studio.app.toneRevert, isNotNull);
    },
  );

  test(
    'Save As preserves the selected slot and its metadata on disk',
    () async {
      await studio.catalog.store(127, emptyPreset().copyWith(name: 'Lead'));
      studio.openLibrary();
      final bank = studio.catalog.library;
      final workspace = DraftWorkspace(
        LibrarySource(
          index: studio.catalog.index,
          title: bank.name,
          activePresetNumber: studio.app.slot,
          names: bank.presets.map((p) => p.name ?? '').toList(),
          presets: bank.presets.map((p) => p.values).toList(),
        ),
      );
      await studio.saveCommit(
        workspace.plan(saveAs: 'Copy').single.request,
        studio.catalog.items,
      );
      final catalog = await reopen();
      addTearDown(catalog.dispose);
      expect(catalog.library.activePresetNumber, 127);
      expect(catalog.library.presets[127].name, 'Lead');
    },
  );

  test(
    'activating the current bank keeps the APP slot, draft and undo',
    () async {
      studio.recall(7);
      final original = studio.values[56];
      studio.edit(56, 99);
      final undo = studio.app.toneRevert!;
      await studio.saveCommit(
        LibrarySave(
          index: studio.catalog.index,
          title: studio.catalog.library.name,
          entries: const [],
          activateOnly: true,
        ),
        studio.catalog.items,
      );
      expect(studio.slot, 7);
      expect(studio.values[56], 99);
      await studio.app.revertTone(undo);
      expect(studio.values[56], original);
    },
  );

  test(
    'renaming disarms Store before saving the new name and author',
    () async {
      studio.edit(56, 99);
      studio.arm();
      final saving = studio.rename(name: 'Encore', author: 'Guest');
      expect(studio.storing, isFalse);
      await saving;
      studio.arm();
      await studio.store(0);
      final saved = await reopen();
      addTearDown(saved.dispose);
      final preset = saved.library.presets.first;
      expect(preset.name, 'Encore');
      expect(preset.author, 'Guest');
      expect(preset.values[56], 99);
    },
  );

  test('a later slot and armed Store survive a pending rename', () async {
    studio.arm();
    final saving = studio.rename(author: 'Guest');
    studio.recall(7);
    studio.arm();
    await saving;
    expect(studio.slot, 7);
    expect(studio.storing, isTrue);
    expect(studio.catalog.library.presets.first.author, 'Guest');
  });

  test('changing either side of Compare cancels the old Store source', () {
    studio.edit(56, 99);
    studio.arm();
    studio.compare();
    expect(studio.storing, isFalse);
    studio.arm();
    studio.compare();
    expect(studio.storing, isFalse);
    expect(studio.values[56], 99);
  });

  test('Compare survives completion of a prior unarmed APP Store', () async {
    studio.edit(56, 99);
    final saving = studio.store(7);
    studio.compare();
    await saving;
    expect(studio.slot, 0);
    expect(studio.comparing, isTrue);
    expect(studio.catalog.library.presets[7].values[56], 99);
  });

  test('new edits supersede an armed or in-flight APP Store', () async {
    studio.edit(56, 99);
    studio.arm();
    studio.edit(56, 101);
    expect(studio.storing, isFalse);
    studio.arm();
    final writing = studio.store(7);
    studio.edit(56, 103);
    await writing;
    expect(studio.app.values[56], 103);
    expect(studio.storing, isFalse);
    final catalog = await reopen();
    addTearDown(catalog.dispose);
    expect(catalog.library.presets[7].values[56], 101);
    expect(studio.app.slot, 0);
  });

  test('a later APP selection survives a delayed Store completion', () async {
    studio.edit(56, 99);
    studio.arm();
    final saving = studio.store(7);
    studio.recall(2);
    await saving;
    expect(studio.app.slot, 2);
    expect(studio.storing, isFalse);
    expect(studio.app.values[56], studio.catalog.library.presets[2].values[56]);
    final catalog = await reopen();
    addTearDown(catalog.dispose);
    expect(catalog.library.presets[7].values[56], 99);
  });

  test('a loaded tone supersedes an unarmed Store at the same slot', () async {
    studio.edit(56, 99);
    final saving = studio.store(0);
    studio.app.loadRaw({...studio.app.rawValues, 56: 72});
    await saving;
    expect(studio.app.slot, 0);
    expect(studio.app.values[56], 36);
    expect(studio.catalog.library.presets[0].values[56], 99);
  });

  test('captured SysEx survives persistence and simulator recovery', () async {
    await studio.switchConnection(true);
    studio.recall(77);
    studio.edit(56, 124);
    await studio.store(77);
    await studio.backup();
    final bytes = studio.amp.bankDump!;
    final catalog = await reopen();
    expect(catalog.items.last.dump, bytes);
    studio.edit(56, 30);
    await studio.store(77);
    expect(studio.amp.compare(bytes), [77]);
    studio.amp.restore(catalog.items.last.dump!);
    expect(studio.amp.compare(bytes), isEmpty);
    studio.arm();
    studio.switchMemory();
    await studio.store(8);
    expect(studio.catalog.library.presets[8].values[56], 124);
  });

  test('concurrent editor cannot overwrite a newer revision', () async {
    final stale = await reopen();
    await studio.rename(name: 'Retain');
    await expectLater(stale.store(0, emptyPreset()), throwsStateError);
    expect((await reopen()).library.presets.first.name, 'Retain');
  });

  test('corrupt memories are reported and preserved', () async {
    final file = Directory('${root.path}/memories')
        .listSync()
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('.gh'));
    await file.writeAsString('damaged');
    final recovered = await reopen();
    expect(recovered.warnings, hasLength(1));
    expect(await file.readAsString(), 'damaged');
  });

  test(
    'reconnect compares prior backup and resolves either direction',
    () async {
      await studio.switchConnection(true);
      studio.edit(56, 90);
      await studio.store(0);
      await studio.backup();
      await studio.switchConnection(true);
      expect(studio.changed, contains(56));
      studio.compare();
      expect(studio.values[56], 90);
      await studio.resolveDrift();
      expect(studio.amp.bank[0]![56], 90);
      expect(studio.previous, isNull);
      await studio.switchConnection(true);
      await studio.resolveDrift();
      expect(studio.catalog.library.presets[0].values[56], 0);
      expect(studio.catalog.items.last.backup, true);
      expect(studio.amp.bank[0]![56], 0);
    },
  );

  for (final (size, scale) in [
    (const Size(1024, 748), 1.0),
    (const Size(320, 568), 2.0),
  ]) {
    testWidgets('Settings and licenses show the release version at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      ownedByRemote = true;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Remote(studio: studio),
        ),
      );
      Future<void> open(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await open('GLOBAL SETTINGS');
      expect(find.text(appVersion), findsOneWidget);
      await open('Version');
      final page = tester.widget<LicensePage>(find.byType(LicensePage));
      expect(page.applicationVersion, appVersion);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'AMP displays the matching stored label without changing metadata',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await studio.switchConnection(true);
      final original = studio.amp.rawBank[0]!;
      ownedByRemote = true;
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      String title() =>
          tester.widget<AmpDisplay>(find.byType(AmpDisplay).first).text;
      expect(title(), 'AMP 1A');
      await tester.runAsync(
        () => studio.catalog.store(
          0,
          Gm40Preset.fromSysex(original, name: 'Stage'),
        ),
      );
      await tester.pumpAndSettle();
      expect(title(), 'Stage');
      studio.editNativeLevel(21, original[21]! ^ 1);
      await tester.pumpAndSettle();
      expect(title(), 'Stage', reason: 'unsaved dials do not relabel a slot');
      await studio.store(0);
      await tester.pumpAndSettle();
      expect(title(), 'AMP 1A');
      expect(studio.catalog.library.presets.first.name, 'Stage');
      expect(studio.catalog.library.presets.first.toSysex(), original);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Remote converts typed tempo to the closest native delay', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ownedByRemote = true;
    studio.app.loadRaw({...studio.app.rawValues, 4: 106});
    await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    for (final (bpm, code, ms) in [
      (100, 107, 600),
      (510, 13, 118),
      (44, 255, 1360),
      (1176, 0, 51),
    ]) {
      await tester.tap(find.byType(AmpDisplay).at(2));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '$bpm');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(studio.app.rawValues[4], code);
      expect(studio.delayMs, ms);
      expect(
        tester
            .widgetList<SegmentText>(find.byType(SegmentText))
            .map((s) => s.text),
        contains('$bpm'),
      );
    }
  });

  testWidgets('front panel opens global settings and library manager', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 748);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    ownedByRemote = true;
    await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    await tester.tap(find.text('GLOBAL SETTINGS'));
    await tester.pumpAndSettle();
    expect(find.text('Version'), findsOneWidget);
    expect(tester.getTopLeft(find.text('APP Omni mode')).dx, closeTo(100, 1));
    expect(find.text('APP ONLY'), findsOneWidget);
    expect(find.text('Keep EQ across presets'), findsOneWidget);
    expect(find.text('Global power amp EQ'), findsNothing);
    expect(find.text('Global power soak'), findsNothing);
    await tester.tap(find.byTooltip('About APP Omni mode'));
    await tester.pumpAndSettle();
    expect(find.textContaining('all 16 channels'), findsOneWidget);
    expect(studio.amp.omni, isFalse);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('About Keep Power Soak across presets'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('does not change the amplifier'),
      findsOneWidget,
    );
    expect(studio.globalSoak, isFalse);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep Power Soak across presets'));
    await tester.pumpAndSettle();
    expect(studio.globalSoak, isTrue);
    await tester.tap(find.text('Default'));
    await tester.pumpAndSettle();
    expect(studio.globalSoak, isFalse);
    await tester.tap(find.text('Midi channel'));
    await tester.pumpAndSettle();
    expect(find.text('MIDI connection'), findsOneWidget);
    expect(find.text('APP Omni mode'), findsOneWidget);
    expect(find.text('APP ONLY'), findsOneWidget);
    expect(find.text('Keep Power Soak across presets'), findsOneWidget);
    final eqHelp = find.byTooltip('About Keep EQ across presets');
    await tester.ensureVisible(eqHelp);
    await tester.pumpAndSettle();
    await tester.tap(eqHelp);
    await tester.pumpAndSettle();
    expect(find.textContaining('Bass, Mid and Treble'), findsOneWidget);
    expect(studio.globalEq, isFalse);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('MIDI connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MIDI connection'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    expect(find.text('Discard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
