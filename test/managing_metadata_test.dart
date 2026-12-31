import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/draft.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

LibrarySource _snapshot(Gm40Library bank, int index) => LibrarySource(
  index: index,
  title: bank.name,
  names: [for (final p in bank.presets) p.displayName],
  originalNames: [for (final p in bank.presets) p.name],
  authors: [for (final p in bank.presets) p.author],
  presets: [for (final p in bank.presets) p.values],
  nativeValues: [for (final p in bank.presets) p.toSysex()],
  readOnly: bank.readOnly,
);

void main() {
  test('Manage persists separate name and author edits without storing fallback labels', () async {
    final root = await Directory.systemTemp.createTemp('om40-credits-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = Catalog(root: root);
    addTearDown(catalog.dispose);
    await catalog.open();
    final driver = FakeMidiDriver();
    final studio = Workstation(
      catalog,
      MidiTransport(driver: driver),
      root: root,
    );
    addTearDown(studio.dispose);

    final tone = emptyPreset().withRaw({
      ...emptyPreset().toSysex(),
      56: 126,
      4: 107,
    });
    final source = Gm40Library(
      name: 'Source',
      readOnly: true,
      presets: [
        tone,
        tone.copyWith(name: '', author: ''),
        tone.copyWith(name: '  Intro  ', author: 'Old credit'),
        tone.copyWith(name: 'Bridge', author: '  Credit  '),
        ...List.generate(124, (_) => emptyPreset()),
      ],
    );
    await catalog.add(Memory(source), activate: false);
    final rows = catalog.items;
    final original = rows.first.library;
    final workspace = DraftWorkspace(_snapshot(original, 0));
    final other = _snapshot(source, 1);
    final draft = workspace.current;
    draft.replace(0, other.entry(0).renamed(null, author: 'Guest'));
    draft.replace(1, other.entry(1).renamed(null, author: 'New credit'));
    draft.replace(2, other.entry(2).renamed(null, author: ''));
    draft.replace(3, other.entry(3).renamed('Chorus'));
    draft.replace(4, draft.entries[0].renamed('Intro'));
    draft.replace(
      5,
      const LibraryEntry.empty().renamed(null, author: 'Composer'),
    );
    draft.replace(6, other.entry(1));
    expect(draft.entries[5].isPlaceholder, isFalse);
    await studio.saveCommit(workspace.plan().single.request, rows);

    final reopened = Catalog(root: root);
    addTearDown(reopened.dispose);
    await reopened.open();
    final saved = reopened.library.presets;
    expect(saved[0].displayName, 'No name');
    expect(saved[0].name, isNull);
    expect(saved[0].author, 'Guest');
    expect(saved[1].name, '');
    expect(saved[1].author, 'New credit');
    expect(saved[2].name, '  Intro  ');
    expect(saved[2].author, '');
    expect(saved[3].name, 'Chorus');
    expect(saved[3].author, '  Credit  ');
    expect(saved[4].name, 'Intro');
    expect(saved[4].author, 'Guest');
    expect(saved[5].displayName, 'Empty preset');
    expect(saved[5].name, isNull);
    expect(saved[5].author, 'Composer');
    expect(saved[6].name, '');
    expect(saved[6].author, '');
    for (final slot in [0, 1, 2, 3, 4, 6]) {
      expect(saved[slot].toSysex(), tone.toSysex());
    }
    expect(reopened.items.last.library.encode(), source.encode());
    expect(driver.writes, isEmpty);
  });
}
