@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

void main() {
  test(
    'Retry can reactivate a completed bank without changing copy sources',
    () async {
      final root = await Directory.systemTemp.createTemp('om40-retry-');
      addTearDown(() => root.delete(recursive: true));
      final catalog = Catalog(root: root);
      await catalog.open();
      await catalog.store(0, emptyPreset().copyWith(name: 'First'));
      await catalog.add(Memory(emptyLibrary('Second bank')));
      await catalog.store(0, emptyPreset().copyWith(name: 'Second'));
      final driver = FakeMidiDriver();
      final studio = Workstation(
        catalog,
        MidiTransport(driver: driver),
        root: root,
      );
      addTearDown(() async {
        studio.dispose();
        await driver.sources.close();
        await driver.setup.close();
      });
      final original = catalog.items;
      final revisions = List.of(original);
      LibrarySource bank(int index) {
        final library = original[index].library;
        return LibrarySource(
          index: index,
          title: library.name,
          names: [for (final p in library.presets) p.name ?? ''],
          presets: [for (final p in library.presets) p.values],
        );
      }

      final a = bank(0);
      final b = bank(1);
      final workspace = DraftWorkspace(a);
      workspace.current.replace(0, b.entry(0));
      workspace.select(b);
      workspace.current.replace(0, a.entry(0));
      Future<void> persist(LibrarySave save) =>
          studio.saveCommit(save, original, expectedRows: revisions);

      // Interrupt the first save after A succeeds. Reopen A in the manager
      // before retrying so B must copy the original tone and then activate A.
      final first = workspace.plan().first;
      await persist(first.request);
      workspace.committed(first.bank);
      workspace.select(a);
      final retry = workspace.plan();
      expect(retry.last.request.activateOnly, isTrue);
      for (final step in retry) {
        await persist(step.request);
        workspace.committed(step.bank);
      }
      expect(catalog.index, 0);
      expect(catalog.items[0].library.presets.first.name, 'Second');
      expect(catalog.items[1].library.presets.first.name, 'First');
      expect(workspace.pending, isEmpty);

      // Only writes made through this workspace advance its expected revision.
      await catalog.store(0, emptyPreset().copyWith(name: 'Outside edit'));
      await expectLater(persist(first.request), throwsStateError);
      expect(catalog.library.presets.first.name, 'Outside edit');
    },
  );
}
