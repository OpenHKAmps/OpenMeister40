import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';
import 'package:openmeister40/storage/legacy_import.dart';

void main() {
  late Directory root;
  late Directory folder;
  late Catalog original;
  late Catalog current;
  File file(String name) => File('${folder.path}/$name');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('openmeister40-migration-');
    original = Catalog(root: Directory('${root.path}/old'));
    await original.open();
    folder = Directory('${root.path}/old/memories');
    current = Catalog(root: root);
    await current.open();
  });

  tearDown(() async {
    original.dispose();
    current.dispose();
    await root.delete(recursive: true);
  });

  Future<Map<String, String>> contents() async => {
    await for (final entity in folder.list(followLinks: false))
      if (entity is File) entity.path: await entity.readAsString(),
  };

  test(
    'preserves order and protected raw data without activation or source edits',
    () async {
      final raw = GmSysex.reportBank(
        List.generate(
          128,
          (i) => GmPreset.fromBytes(List.filled(32, 0)..[27] = i),
        ),
      );
      await original.add(Memory(emptyLibrary('Night')));
      await original.add(fromDump(raw, 'Protected'));
      await original.reorder(2, 0);
      await file('deleted.gh').writeAsString('deleted');
      await file('ignored.plan').writeAsString('untouched');
      final before = await contents();
      final active = current.library;
      final result = await importLegacyFolder(current, folder.path);
      expect(result.imported, 2);
      expect(result.duplicates, 1);
      expect(result.deleted, 1);
      expect(result.skipped, 0);
      expect(result.journalPresent, isTrue);
      expect(result.summary, contains('Transfer'));
      expect(current.library, same(active));
      expect(await contents(), before);
      final reopened = Catalog(root: root);
      addTearDown(reopened.dispose);
      await reopened.open();
      expect(reopened.index, 0);
      expect(reopened.items.map((item) => item.library.name), [
        'My presets',
        'Protected',
        'Night',
      ]);
      expect(reopened.items[1].backup, isTrue);
      expect(reopened.items[1].dump, raw);
      var i = 0;
      for (final path in before.keys.where((name) => name.endsWith('.gh'))) {
        await File(path).rename(file('renamed-${i++}.gh').path);
      }
      final second = await importLegacyFolder(reopened, folder.path);
      expect(second.imported, 0);
      expect(second.duplicates, 3);
      expect(reopened.items.length, 3);
    },
  );

  test('rejects noncanonical records, foreign models, invalid checksums and oversized files', () async {
    await original.add(Memory(emptyLibrary('Night')));
    final sample = (await contents()).entries
        .firstWhere((entry) => entry.key.endsWith('.gh'))
        .value;
    final row = jsonDecode(sample.substring(65)) as Map<String, dynamic>;
    Future<void> malformed(String id, Map<String, dynamic> fields) async {
      final text = jsonEncode({...row, ...fields});
      await file('$id.gh')
          .writeAsString('${sha256.convert(utf8.encode(text))}\n$text');
    }

    await malformed('foreign', {'model': 'GM36'});
    await malformed('version', {'version': 2});
    await malformed('backup', {'sysex': 'AA=='});
    await file('foreign.g36').writeAsString(sample);
    await file('bad.gh').writeAsString('${sample}x');
    final large = await file('huge.gh').open(mode: FileMode.write);
    await large.truncate(6 * 1024 * 1024);
    await large.close();
    await file('order').writeAsString('not JSON');
    final result = await importLegacyFolder(current, folder.path);
    expect(result.orderIgnored, isTrue);
    expect(result.imported, 1);
    expect(result.skipped, 6);
    expect(current.items.length, 2);
  });

  test('never follows links or paths in order metadata', () async {
    final missing = Directory('${root.path}/missing');
    await expectLater(
      importLegacyFolder(current, missing.path),
      throwsFormatException,
    );
    expect(await missing.exists(), isFalse);
    final other = await Directory('${root.path}/other').create();
    await File('${other.path}/foreign.g36').writeAsString('deleted');
    await expectLater(
      importLegacyFolder(current, other.path),
      throwsFormatException,
    );
    await original.add(Memory(emptyLibrary('Night')));
    final selected = await file('active').readAsString();
    final outside = await file(selected).rename('${root.path}/outside.gh');
    await file('order')
        .writeAsString(jsonEncode(['../../outside.gh', outside.path]));
    await Directory(file('directory.gh').path).create();
    if (!Platform.isWindows) {
      await Link(file('link.gh').path).create(outside.path);
      final linked = await Link('${root.path}/link').create(folder.path);
      await expectLater(
        importLegacyFolder(current, linked.path),
        throwsFormatException,
      );
    }
    final result = await importLegacyFolder(current, folder.path);
    expect(result.imported, 0);
    expect(result.skipped, Platform.isWindows ? 1 : 2);
    expect(current.items.length, 1);
  });
}
