@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/generated_title.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

void main() {
  late Directory root;
  late Catalog catalog;

  Future<Catalog> reopen() async {
    final next = Catalog(root: root);
    addTearDown(next.dispose);
    await next.open();
    return next;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('om40-recovery-');
    addTearDown(() => root.delete(recursive: true));
    catalog = await reopen();
  });

  test(
    'unreadable UTF-8 leaves intact banks and backup verification available',
    () async {
      await catalog.store(127, emptyPreset().copyWith(name: 'Lead'));
      final broken = File('${root.path}/memories/broken.gh');
      await broken.writeAsBytes([0xff]);
      final next = await reopen();
      expect(next.warnings.single, contains('broken.gh'));
      expect(next.library.presets.last.name, 'Lead');
      await next.add(Memory(next.library, backup: true), activate: false);
      expect(next.warnings, hasLength(1));
      expect((await reopen()).items.last.backup, isTrue);
      expect(await broken.readAsBytes(), [0xff]);
    },
  );

  test(
    'failed replacement selection leaves the active source intact',
    () async {
      await catalog.add(Memory(emptyLibrary('Other')), activate: false);
      final source = catalog.current;
      final path = '${root.path}/memories/active';
      await File(path).delete();
      await Directory(path).create();
      await expectLater(
        catalog.archive(0),
        throwsA(isA<FileSystemException>()),
      );
      expect(catalog.current, same(source));
      expect(catalog.index, 0);
      await Directory(path).delete();
      await catalog.store(1, emptyPreset().copyWith(name: 'Retained'));
      final next = await reopen();
      expect(next.library.presets[1].name, 'Retained');
      expect(next.items[1].library.name, 'Other');
      expect(next.items.last.backup, isTrue);
    },
  );

  test(
    'generated titles retain whole characters and reserve the label',
    () async {
      final title = '${'a' * 1012}🎸e\u0301${'z' * 8}';
      expect(title.length, 1024);
      final suffix = generatedTitle(title, suffix: ' • recorded');
      expect(suffix, '${'a' * 1012}… • recorded');
      await catalog.add(Memory(emptyLibrary(title)));
      await catalog.archive(catalog.index);
      final recovery = (await reopen()).items.last;
      expect(recovery.library.name, 'Deleted • ${'a' * 1012}…');
      expect(recovery.backup, isTrue);
    },
  );

  test(
    'APP backup of a full-length title survives reopening unchanged',
    () async {
      final name = '🎸' * 512;
      await catalog.add(Memory(emptyLibrary(name)));
      await catalog.store(127, emptyPreset().copyWith(name: 'Finale'));
      final source = catalog.library.encode();
      final driver = FakeMidiDriver();
      addTearDown(driver.sources.close);
      addTearDown(driver.setup.close);
      final studio = Workstation(
        catalog,
        MidiTransport(driver: driver),
        root: root,
      );
      addTearDown(studio.dispose);
      await studio.backup();
      final next = await reopen();
      expect(next.library.encode(), source);
      final copy = next.items.last;
      expect(copy.backup, isTrue);
      expect(copy.library.name.length, lessThanOrEqualTo(1024));
      expect(copy.library.name, contains('… • '));
      expect(copy.library.copyWith(name: name).encode(), source);
      expect(driver.writes, isEmpty);
    },
  );

  test('a dialog reference follows order but rejects replacement', () async {
    await catalog.add(
      Memory(emptyLibrary(catalog.library.name)),
      activate: false,
    );
    final before = catalog.refAt(0);
    await catalog.reorder(0, 1);
    expect(catalog.indexOfRef(before), 1);
    await catalog.save(catalog.library.copyWith(name: 'Revised'));
    expect(() => catalog.indexOfRef(before), throwsStateError);
    final revised = catalog.refAt(1);
    await catalog.archive(1);
    expect(() => catalog.indexOfRef(revised), throwsStateError);
  });
}
