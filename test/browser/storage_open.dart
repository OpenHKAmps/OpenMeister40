@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:openmeister40/storage/storage_web.dart';

import '../backup_fidelity_test.dart' as backup;
import '../gm36_memory_import_test.dart' as legacy;

void main() {
  // Run the same archive fixtures with browser Blobs and IndexedDB. Host
  // tests alone cannot exercise JavaScript's typed-array conversion.
  group('Browser backup export', backup.main);
  group('Browser GM36 import', legacy.main);

  test('concurrent IndexedDB callers can retry a failed open', () async {
    final namespace = 'retry-${DateTime.now().microsecondsSinceEpoch}';
    final name = 'org.openhkamp.openmeister40-$namespace';
    final newer = await idbFactoryWeb.open(
      name,
      version: 2,
      onUpgradeNeeded: (event) => event.database.createObjectStore('records'),
    );
    newer.close();
    addTearDown(() => idbFactoryWeb.deleteDatabase(name));
    final first = LocalStore(namespace);
    final second = LocalStore(namespace);
    final failed = first.database;
    expect(second.database, same(failed));
    await expectLater(failed, throwsA(anything));
    await idbFactoryWeb.deleteDatabase(name);
    await second.put('test', 'saved');
    expect(await first.readAll(), {'test': 'saved'});
    expect(first.database, same(second.database));
    (await first.database).close();
  });
}
