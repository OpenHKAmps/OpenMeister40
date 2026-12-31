import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Windows creates the support directory on lookup, even on first launch.
/// Prefer an initialized current profile, then the original legacy order.
/// An empty directory left by another build must not hide actual records.
Future<Directory> windowsDataRoot(Directory current) async {
  final profiles = current.parent.parent;
  final oldCompany = '${profiles.path}/Glasshead contributors';
  final legacy = [
    Directory('$oldCompany/Glasshead'),
    Directory('$oldCompany/OpenMeister'),
  ];
  for (final candidate in [current, ...legacy]) {
    for (final namespace in ['memories', 'transfers']) {
      final directory = Directory('${candidate.path}/$namespace');
      if (!await directory.exists()) continue;
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File && _isRecord(entry.uri.pathSegments.last)) {
          return candidate;
        }
      }
    }
  }
  for (final candidate in legacy) {
    if (await candidate.exists()) return candidate;
  }
  return current;
}

bool _isRecord(String key) => !key.startsWith('.') && !key.endsWith('.tmp');

/// Native records live under the application support directory.
class LocalStore {
  final String namespace;
  final Object? root;
  LocalStore(this.namespace, {this.root});

  // Pin the same profile for all namespaces and nested writes under a lock.
  // A failed lookup must still allow the startup Retry action to work.
  static Future<Directory>? _windowsRoot;

  static Future<Directory> _resolveWindowsRoot() async {
    try {
      return await windowsDataRoot(await getApplicationSupportDirectory());
    } catch (_) {
      _windowsRoot = null;
      rethrow;
    }
  }

  Future<Directory> _directory() async {
    _validate(namespace);
    final parent =
        root as Directory? ??
        await (Platform.isWindows
            ? _windowsRoot ??= _resolveWindowsRoot()
            : getApplicationSupportDirectory());
    return Directory('${parent.path}/$namespace').create(recursive: true);
  }

  void _validate(String key) {
    if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*$').hasMatch(key)) {
      throw ArgumentError.value(key, 'key');
    }
  }

  /// Opt in to partial reads only when the caller can surface a warning.
  /// Directory failures remain fatal, as do failures without a handler.
  Future<Map<String, String>> readAll({
    void Function(String key)? onUnreadable,
  }) async {
    final entries = <String, String>{};
    await for (final file in (await _directory()).list(followLinks: false)) {
      if (file is! File) continue;
      final key = file.uri.pathSegments.last;
      if (!_isRecord(key)) continue;
      try {
        entries[key] = await file.readAsString();
      } on FileSystemException {
        if (onUnreadable == null) rethrow;
        onUnreadable(key);
      } on FormatException {
        if (onUnreadable == null) rethrow;
        onUnreadable(key);
      }
    }
    return entries;
  }

  /// Publish only complete records. Reserving the final name with an empty
  /// file can leave a corrupt memory if the OS destroys the activity mid-save.
  Future<bool> insert(String key, String value) => _withLock(key, (file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound) return false;
    await put(key, value);
    return true;
  });

  Future<void> put(String key, String value) async {
    _validate(key);
    final path = '${(await _directory()).path}/$key';
    final file = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await file.writeAsString(value, flush: true);
    await file.rename(path);
  }

  // OS locks can be process-scoped. Also reject overlapping actions in the
  // same isolate before touching the shared lock file.
  static final _busy = <String>{};

  /// Serialize inserts and edits with other OpenMeister windows.
  /// A separate lock survives the atomic rename in put. The OS releases it
  /// if a process exits. External editors do not participate in this lock.
  Future<T> _withLock<T>(String key, Future<T> Function(File) action) async {
    _validate(key);
    final path = (await _directory()).path;
    if (!_busy.add(path)) throw StateError('Library busy. Try again.');
    try {
      final handle = await File('$path/.records.lock')
          .open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        return await action(File('$path/$key'));
      } finally {
        await handle.close();
      }
    } finally {
      _busy.remove(path);
    }
  }

  Future<bool> replaceIfUnchanged(String key, String expected, String value) =>
      _withLock(key, (file) async {
        if (!await file.exists() || await file.readAsString() != expected) {
          return false;
        }
        await put(key, value);
        return true;
      });

  Future<void> remove(String key) => _withLock(key, (file) async {
    if (await file.exists()) await file.delete();
  });
}
