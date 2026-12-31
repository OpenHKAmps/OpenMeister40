import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

LibrarySource _snapshot(List<Memory> rows, int index) {
  final row = rows[index];
  final presets = row.library.presets;
  return LibrarySource(
    index: index,
    title: row.library.name,
    names: [for (final preset in presets) preset.name ?? 'Empty preset'],
    authors: [for (final preset in presets) preset.author],
    presets: [for (final preset in presets) preset.values],
    readOnly: row.backup || row.library.readOnly,
  );
}

void main() {
  late Directory root;
  late Workstation studio;
  late Catalog catalog;

  Future<Catalog> reopen() async {
    final next = Catalog(root: root);
    await next.open();
    return next;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('openmeister40-draft-');
    catalog = await reopen();
    studio = Workstation(catalog, MidiTransport());
  });
  tearDown(() async {
    studio.dispose();
    await root.delete(recursive: true);
  });

  test(
    'two-way copy resolves original records, including sub-CC precision',
    () async {
      final tone = Gm40Preset.fromSysex(
        {...emptyPreset().toSysex(), 56: 93},
        name: 'Warm',
        author: 'Band A',
      );
      await catalog.store(0, tone);
      await catalog.add(Memory(emptyLibrary('Other')));
      await catalog.store(
        0,
        emptyPreset().copyWith(name: 'Bright', author: 'Band B'),
      );
      final originals = catalog.items;
      final first = _snapshot(originals, 0);
      final second = _snapshot(originals, 1);
      final space = DraftWorkspace(first);
      space.current.replace(0, second.entry(0));
      space.select(second);
      space.current.replace(0, first.entry(0).renamed('Encore'));
      for (final step in space.plan()) {
        await studio.saveCommit(step.request, originals);
        space.committed(step.bank);
      }
      final reopened = await reopen();
      expect(reopened.index, 1);
      expect(reopened.items[0].library.presets.first.name, 'Bright');
      expect(reopened.items[0].library.presets.first.author, 'Band B');
      expect(reopened.library.presets.first.name, 'Encore');
      expect(reopened.library.presets.first.author, 'Band A');
      expect(reopened.library.presets.first.toSysex(), tone.toSysex());
      expect(space.pending, isEmpty);
    },
  );

  test('Save As and empty entries preserve original and create an independent library', () async {
    await catalog.store(0, emptyPreset().copyWith(name: 'Retain'));
    final originals = catalog.items;
    final space = DraftWorkspace(_snapshot(originals, 0));
    space.current.replace(0, const LibraryEntry.empty().renamed('Blank'));
    await studio.saveCommit(
      space.plan(saveAs: 'Copy').single.request,
      originals,
    );
    final reopened = await reopen();
    expect(reopened.items.first.library.presets.first.name, 'Retain');
    expect(reopened.library.name, 'Copy');
    expect(reopened.library.presets.first.name, 'Blank');
    expect(reopened.library.presets, hasLength(128));
    await studio.saveCommit(
      space.plan(saveAs: 'Another').single.request,
      originals,
    );
    expect(catalog.items, hasLength(3));
  });

  test('activation is read-only and a reordered target is rejected', () async {
    await catalog.add(Memory(emptyLibrary('Other')));
    final originals = catalog.items;
    final space = DraftWorkspace(_snapshot(originals, 0));
    await studio.saveCommit(space.plan().single.request, originals);
    expect(catalog.current, same(originals.first));
    await catalog.reorder(0, 1);
    space.current.replace(0, const LibraryEntry.empty());
    await expectLater(
      studio.saveCommit(space.plan().single.request, originals),
      throwsStateError,
    );
    expect(catalog.current, same(originals.first));
  });
}
