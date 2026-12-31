@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/storage/storage_native.dart';

/// Simulate cancellation between claiming the record key and publishing data.
class _InterruptedStore extends LocalStore {
  _InterruptedStore(super.namespace, {super.root});

  @override
  Future<void> put(String key, String value) async {
    throw const FileSystemException('Interrupted');
  }
}

void main() {
  test('Windows profiles retain both earlier product locations', () async {
    final root = await Directory.systemTemp.createTemp(
      'openmeister40-profile-',
    );
    addTearDown(() => root.delete(recursive: true));
    final current = Directory(
      '${root.path}/OpenHKAmp contributors/OpenMeister',
    );
    expect(await windowsDataRoot(current), same(current));
    for (final product in ['OpenMeister', 'Glasshead']) {
      final old = Directory('${root.path}/Glasshead contributors/$product');
      await old.create(recursive: true);
      expect((await windowsDataRoot(current)).path, old.path);
    }
  });
  test('Windows ignores empty profiles and prefers current records', () async {
    final root = await Directory.systemTemp.createTemp(
      'openmeister40-profile-',
    );
    addTearDown(() => root.delete(recursive: true));
    final current = Directory(
      '${root.path}/OpenHKAmp contributors/OpenMeister',
    );
    final older = Directory('${root.path}/Glasshead contributors/Glasshead');
    final previous = Directory(
      '${root.path}/Glasshead contributors/OpenMeister',
    );
    await current.create(recursive: true);
    await older.create(recursive: true);
    await LocalStore('memories', root: previous).put('legacy.gh', 'old');
    final memories = LocalStore('memories', root: current);
    await memories.put('interrupted.tmp', 'partial');
    await File('${current.path}/memories/.records.lock').create();
    expect((await windowsDataRoot(current)).path, previous.path);

    await LocalStore('transfers', root: current).put('attempt.plan', 'pending');
    expect(await windowsDataRoot(current), same(current));
    await memories.put('bank.gh', 'new');
    await LocalStore('memories', root: older).put('bank.gh', 'older');
    await LocalStore('transfers', root: current).remove('attempt.plan');
    expect(await windowsDataRoot(current), same(current));
    expect(await memories.readAll(), {'bank.gh': 'new'});
  });
  test(
    'interrupted insert leaves no empty memory and releases its lock',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'openmeister40-storage-',
      );
      addTearDown(() => root.delete(recursive: true));
      final broken = _InterruptedStore('memories', root: root);
      final store = LocalStore('memories', root: root);
      expect(await store.insert('old.gh', 'existing'), isTrue);
      await expectLater(
        broken.insert('new.gh', 'interrupted'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await store.readAll(), {'old.gh': 'existing'});
      expect(await store.insert('new.gh', 'complete'), isTrue);
      expect(await store.insert('new.gh', 'would replace'), isFalse);
      expect(await store.readAll(), {
        'old.gh': 'existing',
        'new.gh': 'complete',
      });
    },
  );
}
