import 'dart:convert';

import 'storage.dart';

/// Display preferences only. MIDI permissions are always session-scoped.
class DisplayPreferences {
  DisplayPreferences({Object? root})
    : _store = LocalStore('preferences', root: root);
  final LocalStore _store;
  static const _key = 'display.json';
  static const _version = 1;
  Map<String, dynamic> _fields = {};
  Future<void> _pending = Future.value();
  bool _writable = false;
  String? _persisted;

  bool get showValues => _fields['showValues'] != false;

  Future<void> open() async {
    _writable = false;
    await _pending;
    _fields = {};
    final text = (await _store.readAll())[_key];
    if (text != null) {
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic> || data['version'] != _version) {
        throw const FormatException('Unsupported display preferences.');
      }
      _fields = data;
    }
    _persisted = text;
    _writable = true;
  }

  /// Serialize rapid toggles, and preserve fields added within this version.
  Future<void> setShowValues(bool enabled) {
    _fields['showValues'] = enabled;
    if (!_writable) {
      return Future.error(StateError('Display preferences are read-only.'));
    }
    final text = jsonEncode({..._fields, 'version': _version});
    final save = _pending.then((_) async {
      // Use the previous queued save's exact bytes, including unknown fields.
      // Another window may have changed the record or upgraded its schema.
      final expected = _persisted;
      final saved = expected == null
          ? await _store.insert(_key, text)
          : await _store.replaceIfUnchanged(_key, expected, text);
      if (!saved) {
        throw StateError('Display preferences changed. Reopen to save.');
      }
      _persisted = text;
    });
    _pending = save.catchError((Object _) {});
    return save;
  }
}
