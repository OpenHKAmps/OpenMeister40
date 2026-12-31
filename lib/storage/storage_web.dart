import 'package:idb_shim/idb_browser.dart';

/// Keep each library in its own persistent IndexedDB database. Report failures
/// to the caller so the UI never claims a memory-only write was persisted.
class LocalStore {
  final String namespace;
  LocalStore(this.namespace, {Object? root});
  static final _db = <String, Future<Database>>{};
  Future<Database> get database =>
      _db.putIfAbsent(namespace, () => Future.microtask(_open));

  // Concurrent callers share one attempt. Evict its failure before any
  // caller can retry, without resetting other namespaces or successful opens.
  Future<Database> _open() async {
    try {
      return await idbFactoryWeb.open(
        // Persistent database key shared with earlier builds on this origin.
        switch (namespace) {
          'memories' || 'transfers' => 'glasshead-$namespace',
          _ => 'org.openhkamp.openmeister40-$namespace',
        },
        version: 1,
        onUpgradeNeeded: (event) {
          event.database.createObjectStore('records');
        },
      );
    } catch (_) {
      _db.remove(namespace);
      rethrow;
    }
  }

  Future<Map<String, String>> readAll({
    void Function(String key)? onUnreadable,
  }) async {
    final tx = (await database).transaction('records', idbModeReadOnly);
    final store = tx.objectStore('records');
    final lists = await Future.wait([store.getAllKeys(), store.getAll()]);
    await tx.completed;
    final rows = <String, String>{};
    for (int i = 0; i < lists[0].length; i++) {
      final key = lists[0][i] as String;
      final value = lists[1][i];
      if (value is! String && onUnreadable != null) {
        onUnreadable(key);
      } else {
        rows[key] = value as String;
      }
    }
    return rows;
  }

  /// Check and insert in one transaction, including across browser tabs.
  Future<bool> insert(String key, String value) async {
    final tx = (await database).transaction('records', idbModeReadWrite);
    final records = tx.objectStore('records');
    final free = await records.getObject(key) == null;
    if (free) await records.add(value, key);
    await tx.completed;
    return free;
  }

  Future<void> put(String key, String value) async {
    final tx = (await database).transaction('records', idbModeReadWrite);
    await tx.objectStore('records').put(value, key);
    await tx.completed;
  }

  /// Test the exact record and update it in one transaction across tabs.
  Future<bool> replaceIfUnchanged(
    String key,
    String expected,
    String value,
  ) async {
    final tx = (await database).transaction('records', idbModeReadWrite);
    final records = tx.objectStore('records');
    final matches = await records.getObject(key) == expected;
    if (matches) await records.put(value, key);
    await tx.completed;
    return matches;
  }

  Future<void> remove(String key) async {
    final tx = (await database).transaction('records', idbModeReadWrite);
    await tx.objectStore('records').delete(key);
    await tx.completed;
  }
}
