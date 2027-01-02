import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../library/codec.dart';
import '../library/generated_title.dart';
import '../protocol/sysex.dart';
import 'storage.dart';

Gm40Preset emptyPreset() => Gm40Preset.empty();

Gm40Library emptyLibrary(String name) =>
    Gm40Library(name: name, presets: List.generate(128, (_) => emptyPreset()));

/// Provenance for an explicit bank read, independent of its display name.
/// Store only the hashed port-pair label or the simulator identifier.
final class BankCapture {
  BankCapture(this.route, DateTime timestamp) : time = timestamp.toUtc() {
    if (route != 'Simulator' &&
        !RegExp(r'^AMP [0-9a-f]{12}$').hasMatch(route)) {
      throw const FormatException('Invalid bank capture route');
    }
  }
  final String route;
  final DateTime time;

  Map<String, String> toJson() => {
    'route': route,
    'time': time.toIso8601String(),
  };

  factory BankCapture.fromJson(Map<String, dynamic> data) {
    final time = DateTime.parse(data['time'] as String);
    if (!time.isUtc) throw const FormatException('Capture needs UTC time');
    return BankCapture(data['route'] as String, time);
  }
}

/// An immutable backup may also retain the exact incoming MIDI frame.
/// Always edit a duplicate. This preserves the original even across restarts.
class Memory {
  Memory(
    this.library, {
    this.backup = false,
    Uint8List? dump,
    this.capture,
    Uint8List? factoryReport,
  }) : dump = dump == null ? null : _verifyBackup(library, backup, dump),
       factoryReport = factoryReport == null
           ? null
           : Uint8List.fromList(factoryReport).asUnmodifiableView() {
    if (this.factoryReport case final report?) {
      final frame = GmSysex.decode(report);
      if (backup ||
          !library.readOnly ||
          frame.command != 0x51 ||
          !frame.factoryBank.indexed.every(
            (entry) =>
                mapEquals(entry.$2.values, library.presets[entry.$1].toSysex()),
          )) {
        throw const FormatException('Factory report and reference differ');
      }
    }
    if (capture != null && dump == null) {
      throw const FormatException('A capture requires a full bank report');
    }
  }

  /// Both the display and the raw export must describe the same 128 tones.
  /// Validate this invariant even for a correctly checksummed disk record.
  /// The library cannot express reserved bytes, so compare only known fields.
  static Uint8List _verifyBackup(
    Gm40Library library,
    bool backup,
    Uint8List source,
  ) {
    final bytes = Uint8List.fromList(source).asUnmodifiableView();
    final frame = GmSysex.decode(bytes);
    if (!backup || !frame.fromAmp || frame.command != 0x41) {
      throw const FormatException('Expected a protected GM40 bank report');
    }
    for (final (index, preset) in frame.bank.indexed) {
      if (!mapEquals(preset.values, library.presets[index].toSysex())) {
        throw const FormatException('GM40 backup and memory differ');
      }
    }
    return bytes;
  }

  final Gm40Library library;
  final bool backup;
  final Uint8List? dump;

  /// Retain the exact factory report separately from restorable user dumps.
  final Uint8List? factoryReport;

  /// Absent for legacy records, copies, imports and transfer preflights.
  final BankCapture? capture;

  String serialize() {
    final payload = jsonEncode({
      'version': 1,
      'backup': backup,
      'library': base64Encode(library.encode()),
      if (factoryReport != null) 'factoryReport': base64Encode(factoryReport!),
      if (dump != null) 'sysex': base64Encode(dump!),
      if (capture != null) 'capture': capture!.toJson(),
    });
    return '${sha256.convert(utf8.encode(payload))}\n$payload';
  }

  factory Memory.parse(String text) {
    final payload = text.substring(text.indexOf('\n') + 1);
    if (sha256.convert(utf8.encode(payload)).toString() !=
        text.split('\n').first) {
      throw const FormatException('Memory checksum mismatch');
    }
    final row = jsonDecode(payload);
    if (row['version'] != 1) {
      throw const FormatException('Unsupported memory version');
    }
    return Memory(
      Gm40Library.decode(base64Decode(row['library'])),
      backup: row['backup'],
      factoryReport: row['factoryReport'] == null
          ? null
          : base64Decode(row['factoryReport']),
      dump: row['sysex'] == null ? null : base64Decode(row['sysex']),
      capture: row['capture'] == null
          ? null
          : BankCapture.fromJson(row['capture']),
    );
  }
}

/// Stable identity plus the immutable revision presented in a dialog.
final class CatalogRef {
  const CatalogRef._(this.key, this.memory);
  final String key;
  final Memory memory;
}

/// Commit to disk before announcing a change. Each editor keeps its original
/// record so simultaneous windows cannot silently replace one another's work.
class Catalog extends ChangeNotifier {
  Catalog({Object? root}) : _store = LocalStore('memories', root: root);
  final LocalStore _store;
  final _records = <String, String>{};
  final _items = <String, Memory>{};
  Future<void> _imports = Future<void>.value();
  final warnings = <String>[];
  String? _active;
  String? _savedOrder;
  int get index => _items.keys.toList().indexOf(_active!);
  List<Memory> get items => List.unmodifiable(_items.values);
  Memory get current => _items[_active]!;
  Gm40Library get library => current.library;
  bool get locked => current.backup || library.readOnly;

  CatalogRef refAt(int position) {
    final key = _items.keys.elementAt(position);
    return CatalogRef._(key, _items[key]!);
  }

  /// Reordering preserves the reference. Editing or deleting invalidates it.
  int indexOfRef(CatalogRef ref) {
    if (!identical(_items[ref.key], ref.memory)) {
      throw StateError('This memory has changed. Reopen the library.');
    }
    return _items.keys.toList().indexOf(ref.key);
  }

  void _unreadable(String key) {
    final warning = '$key preserved but unreadable';
    if (!warnings.contains(warning)) warnings.add(warning);
  }

  /// Order is auxiliary metadata. New imports append in creation order,
  /// and obsolete IDs (including deleted memories) cannot revive a record.
  Iterable<String> _orderedKeys(Map<String, String> rows) {
    final available = rows.keys.where((k) => k.endsWith('.gh')).toList()
      ..sort();
    _savedOrder = rows['order'];
    if (_savedOrder == null) return available;
    try {
      final saved = List<String>.from(jsonDecode(_savedOrder!) as List);
      return {
        ...saved.where((key) => key.endsWith('.gh') && rows.containsKey(key)),
        ...available,
      };
    } catch (_) {
      warnings.add(
        'Memory order unreadable. Showing memories in creation order.',
      );
      return available;
    }
  }

  Future<void> open() async {
    warnings.clear();
    final rows = await _store.readAll(onUnreadable: _unreadable);
    _items.clear();
    _records.clear();
    for (final key in _orderedKeys(rows)) {
      try {
        if (rows[key] == 'deleted') continue;
        _items[key] = Memory.parse(rows[key]!);
        _records[key] = rows[key]!;
      } catch (e) {
        warnings.add('$key preserved but unreadable ($e)');
      }
    }
    if (_items.isEmpty) {
      await add(Memory(emptyLibrary('My presets')));
    } else {
      _active = _items.containsKey(rows['active'])
          ? rows['active']
          : _items.keys.first;
      notifyListeners();
    }
  }

  /// Both positions are zero-based. The destination is the final index
  /// after removal. No preset or backup data is rewritten when sorting.
  Future<void> reorder(int from, int to) async {
    final keys = _items.keys.toList();
    RangeError.checkValidIndex(from, keys, 'from');
    RangeError.checkValidIndex(to, keys, 'to');
    if (from == to) return;
    keys.insert(to, keys.removeAt(from));
    final next = jsonEncode(keys);
    final previous = _savedOrder;
    final committed = previous == null
        ? await _store.insert('order', next)
        : await _store.replaceIfUnchanged('order', previous, next);
    if (!committed) {
      throw StateError(
        'Memory order changed in another window. Reopen the library.',
      );
    }
    _savedOrder = next;
    // Retain asynchronous imports and edits that arrived during the write.
    final updated = <String, Memory>{
      for (final key in keys)
        if (_items.containsKey(key)) key: _items[key]!,
      ..._items,
    };
    _items
      ..clear()
      ..addAll(updated);
    notifyListeners();
  }

  Future<void> select(int position) async {
    final ref = refAt(position);
    await _store.put('active', ref.key);
    indexOfRef(ref);
    _active = ref.key;
    notifyListeners();
  }

  Future<void> add(Memory memory, {bool activate = true}) async {
    final key = '${DateTime.now().microsecondsSinceEpoch}.gh';
    await _add(key, memory, activate);
  }

  /// File-open events and manual imports share one queue. Assign the display
  /// title after earlier inserts so both paths see the same set of names.
  Future<Memory> addImported(Memory source, {bool activate = true}) {
    final operation = _imports.then((_) async {
      final title = availableTitle(
        source.library.name,
        _items.values.map((item) => item.library.name),
      );
      final memory = title == source.library.name
          ? source
          : Memory(
              source.library.copyWith(name: title),
              backup: source.backup,
              dump: source.dump,
              factoryReport: source.factoryReport,
              capture: source.capture,
            );
      await add(memory, activate: activate);
      return memory;
    });
    // The caller gets the original failure. Later files can still succeed.
    _imports = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  String _referenceKey(String digest) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      throw ArgumentError.value(digest, 'digest', 'Expected a SHA-256 digest');
    }
    return 'reference_$digest.gh';
  }

  bool hasReference(String digest) => _items.containsKey(_referenceKey(digest));

  /// Only explicitly imported catalogue entries participate in matching
  /// across slots. Ordinary user banks and recovery copies stay independent.
  Iterable<Gm40Library> get references => _items.entries
      .where((entry) => entry.key.startsWith('reference_'))
      .map((entry) => entry.value.library);

  Gm40Library? referenceLibrary(String digest) =>
      _items[_referenceKey(digest)]?.library;

  /// Content-addressed references are immutable and never interrupt a draft.
  /// Exclusive storage insertion closes the race between windows. Ordinary
  /// imports and explicit duplicates retain their independent editable IDs.
  Future<void> addReference(Memory source, String digest) {
    final key = _referenceKey(digest);
    final memory = Memory(
      source.library.copyWith(readOnly: true),
      backup: source.backup,
      dump: source.dump,
      factoryReport: source.factoryReport,
    );
    return _add(key, memory, false);
  }

  Future<void> _add(String key, Memory memory, bool activate) async {
    final text = memory.serialize();
    Memory.parse(text);
    if (!await _store.insert(key, text)) {
      throw StateError(
        key.startsWith('reference_')
            ? 'Reference already stored. Reopen the Library to refresh.'
            : 'Concurrent creation. Retry.',
      );
    }
    // A backup may gate the next operation. Verify persisted bytes before
    // announcing it or letting the caller continue to archive a source.
    if (memory.backup &&
        (await _store.readAll(onUnreadable: _unreadable))[key] != text) {
      throw StateError('Backup readback failed. The source is unchanged.');
    }
    _items[key] = memory;
    _records[key] = text;
    if (activate) {
      await select(_items.length - 1);
    } else {
      notifyListeners();
    }
  }

  /// Rename the revision shown in the dialog without leaving another bank
  /// active. The editor stays covered until its selection is restored.
  Future<Memory> renameMemory(CatalogRef ref, String name) async {
    final previous = refAt(index);
    final position = indexOfRef(ref);
    if (previous.key != ref.key) await select(position);
    try {
      if (!identical(current, ref.memory)) {
        throw StateError('Memory changed. Select it again.');
      }
      await save(ref.memory.library.copyWith(name: name));
      return _items[ref.key]!;
    } finally {
      if (previous.key != ref.key && _active == ref.key) {
        await select(indexOfRef(previous));
      }
    }
  }

  Future<void> save(Gm40Library updated) async {
    if (locked) throw StateError('Duplicate this memory to edit it.');
    final key = _active!;
    final memory = Memory(updated);
    final text = memory.serialize();
    Memory.parse(text);
    if (!await _store.replaceIfUnchanged(key, _records[key]!, text)) {
      throw StateError(
        'Memory changed in another window. Reopen before saving.',
      );
    }
    _items[key] = memory;
    _records[key] = text;
    notifyListeners();
  }

  /// Preserve a recovery copy before removing a writable local memory.
  /// Use a tombstone in the same transaction to reject stale editor saves.
  Future<void> archive(int position) async {
    final key = _items.keys.elementAt(position);
    final row = _items[key]!;
    if (row.backup || row.library.readOnly) {
      throw StateError('Protected memory');
    }
    final original = _records[key]!;
    await add(
      Memory(
        row.library.copyWith(
          name: generatedTitle(row.library.name, prefix: 'Deleted • '),
        ),
        backup: true,
      ),
      activate: false,
    );
    // Persist a valid replacement selection before committing a tombstone.
    // If that write fails the original is still active and editable.
    String? replacement;
    if (_active == key) {
      final next = _items.entries.where(
        (entry) =>
            entry.key != key &&
            !entry.value.backup &&
            !entry.value.library.readOnly,
      );
      if (next.isEmpty) {
        await add(Memory(emptyLibrary('My presets')), activate: false);
      }
      replacement = next.first.key;
      await _store.put('active', replacement);
    }
    if (!await _store.replaceIfUnchanged(key, original, 'deleted')) {
      throw StateError('This memory has changed. Reopen before deleting.');
    }
    _items.remove(key);
    _records.remove(key);
    if (_active == key) {
      _active = _items.containsKey(replacement)
          ? replacement
          : _items.keys.first;
    }
    notifyListeners();
  }

  Future<void> store(int slot, Gm40Preset preset) => save(
    library.copyWith(
      activePresetNumber: slot,
      presets: List.of(library.presets)..[slot] = preset,
    ),
  );
}
