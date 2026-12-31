/// A snapshot used on the two sides of the preset manager. A null [index]
/// denotes the active memory. Preset slots are always zero-based.
class LibrarySource {
  const LibrarySource({
    required this.title,
    required this.names,
    required this.presets,
    this.index,
    this.activePresetNumber,
    this.readOnly = false,
    this.authors = const [],
  }) : assert(names.length == presets.length);

  final String title;
  final List<String> names;
  final List<Map<int, int>> presets;
  final int? index;
  final int? activePresetNumber;
  final bool readOnly;
  final List<String?> authors;

  LibraryEntry entry(int slot) => LibraryEntry._(this, slot, names[slot]);
}

/// Reference to an original preset. Saving can copy the entire record,
/// including unrecognized metadata, even after multiple moves or renames.
/// Only an explicitly empty slot has no source.
class LibraryEntry {
  const LibraryEntry._(this.source, this.slot, this.name);
  const LibraryEntry.empty() : this._(null, 0, 'Empty preset');

  final LibrarySource? source;
  final int slot;
  final String name;

  /// Author is stored separately, so a rename never flattens the credit
  /// into the preset name in exported archives.
  String get label {
    final authors = source?.authors;
    if (authors == null || slot >= authors.length) return name;
    final author = authors[slot]?.trim() ?? '';
    return author.isEmpty ? name : '$name - $author';
  }

  Map<int, int> get values => source?.presets[slot] ?? const {};
  LibraryEntry renamed(String name) => LibraryEntry._(source, slot, name);
}

/// Fixed-length draft for the Manage screen. Each undo frame stores only
/// references to immutable entries. Neither memory is modified in place.
class LibraryDraft {
  LibraryDraft(LibrarySource source)
    : _entries = List.unmodifiable(
        List.generate(source.names.length, source.entry),
      );

  LibraryDraft.empty(int length)
    : _entries = List.unmodifiable(
        List.filled(length, const LibraryEntry.empty()),
      );

  /// A successful commit ends this undo sequence. Other destination
  /// drafts may still be pending if a later save fails.
  void markSaved() => _history.clear();

  List<LibraryEntry> _entries;
  final _history = <List<LibraryEntry>>[];

  List<LibraryEntry> get entries => _entries;
  bool get dirty => _history.isNotEmpty;

  void _apply(void Function(List<LibraryEntry>) change) {
    final next = [..._entries];
    change(next);
    assert(next.length == _entries.length);
    _history.add(_entries);
    _entries = List.unmodifiable(next);
  }

  void undo() {
    if (dirty) _entries = _history.removeLast();
  }

  void replace(int index, LibraryEntry item) =>
      _apply((items) => items[index] = item);

  void move(int from, int to) {
    if (from == to) return;
    _apply((items) => items.insert(to, items.removeAt(from)));
  }

  /// Callers must confirm truncating an occupied last slot first.
  void insert(int index, LibraryEntry item) {
    RangeError.checkValidIndex(index, _entries);
    _apply((items) {
      items.insert(index, item);
      items.removeLast();
    });
  }

  void delete(int index) => _apply((items) {
    items.removeAt(index);
    items.add(const LibraryEntry.empty());
  });
}

/// An immutable commit request. The catalog at the time Manage opened
/// resolves all source and destination indexes. A null destination creates
/// a separate memory. Activation alone must never rewrite a preset.
class LibrarySave {
  const LibrarySave({
    required this.index,
    this.activePresetNumber,
    required this.title,
    required this.entries,
    required this.activateOnly,
  });
  final int? index;
  final int? activePresetNumber;
  final String title;
  final List<LibraryEntry> entries;
  final bool activateOnly;
}

/// Independent edits and undo histories per destination. The key is the
/// snapshot itself, not the memory name (which need not be unique).
class DraftWorkspace {
  DraftWorkspace(this.active) {
    select(active);
  }

  final _drafts = <LibrarySource, LibraryDraft>{};
  final _new = <LibrarySource>{};
  LibrarySource active;
  LibraryDraft get current => _drafts[active]!;
  Iterable<LibrarySource> get newBanks => _new;
  bool changed(LibrarySource bank) =>
      _new.contains(bank) || (_drafts[bank]?.dirty ?? false);
  Iterable<LibrarySource> get pending => _drafts.keys.where(changed);

  void select(LibrarySource bank) {
    if (bank.readOnly) throw StateError('Protected memory');
    _drafts.putIfAbsent(bank, () => LibraryDraft(bank));
    active = bank;
  }

  void create(String title) {
    final count = current.entries.length;
    final bank = LibrarySource(
      title: title,
      names: List.filled(count, 'Empty preset', growable: false),
      presets: List.filled(count, const <int, int>{}, growable: false),
    );
    _new.add(bank);
    _drafts[bank] = LibraryDraft.empty(count);
    active = bank;
  }

  /// Commit the active destination last to leave it selected in the editor.
  /// Save As redirects that last write and leaves the original unchanged.
  List<({LibrarySource bank, LibrarySave request})> plan({String? saveAs}) {
    return [
      for (final bank in [...pending.where((b) => b != active), active])
        (
          bank: bank,
          request: LibrarySave(
            index: bank == active && saveAs != null ? null : bank.index,
            activePresetNumber: bank.activePresetNumber,
            title: bank == active && saveAs != null ? saveAs : bank.title,
            entries: _drafts[bank]!.entries,
            activateOnly: !changed(bank) && saveAs == null,
          ),
        ),
    ];
  }

  void committed(LibrarySource bank) {
    _drafts[bank]!.markSaved();
    // New catalog IDs are assigned during persistence. A completed new
    // memory is visible on reopening, never offered twice on retry.
    if (_new.remove(bank) && bank != active) _drafts.remove(bank);
  }
}
