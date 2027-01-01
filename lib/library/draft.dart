/// A snapshot used on the two sides of the preset manager. A null [index]
/// denotes the active memory. Preset slots are always zero-based.
class LibrarySource {
  const LibrarySource({
    required this.title,
    required this.names,
    this.originalNames,
    this.emptySlots = const {},
    required this.presets,
    this.nativeValues,
    this.delayCodes,
    this.index,
    this.activePresetNumber,
    this.readOnly = false,
    this.authors = const [],
  }) : assert(names.length == presets.length),
       assert(originalNames == null || originalNames.length == presets.length),
       assert(nativeValues == null || nativeValues.length == presets.length),
       assert(delayCodes == null || delayCodes.length == presets.length);

  final String title;
  final List<String> names;

  /// Archive names before applying display labels such as “No name”. A
  /// names-only source supplies its stored names directly through [names].
  final List<String?>? originalNames;

  /// Slots known to be empty in the original archive. An unrecognised
  /// record still gets a prompt, even if its display name looks empty.
  final Set<int> emptySlots;
  final List<Map<int, int>> presets;

  /// Original SysEx fields by slot. Keep them with the source snapshot so
  /// a copied or renamed entry retains level steps hidden by its CC values.
  final List<Map<int, int>>? nativeValues;

  /// Native Delay Time for each source slot, when available. Adjacent
  /// positions can share a CC value, even after a draft copy or rename.
  final List<int>? delayCodes;
  final int? index;
  final int? activePresetNumber;
  final bool readOnly;
  final List<String?> authors;

  LibraryEntry entry(int slot) => LibraryEntry._(this, slot);
}

/// Reference to an original preset. Saving can copy the entire record,
/// including unrecognized metadata, even after multiple moves or renames.
/// Only an explicitly empty slot has no source.
class LibraryEntry {
  const LibraryEntry._(
    this.source,
    this.slot, {
    this.nameOverride,
    this.authorOverride,
  });
  const LibraryEntry.empty() : this._(null, 0);

  final LibrarySource? source;
  final int slot;

  /// Null means retain the original archive field, including its distinction
  /// between nil and blank. An explicitly cleared credit uses an empty string.
  final String? nameOverride;
  final String? authorOverride;

  String? get _originalName {
    final originals = source?.originalNames;
    return originals == null ? source?.names[slot] : originals[slot];
  }

  String? get _originalAuthor {
    final authors = source?.authors;
    return authors == null || slot >= authors.length ? null : authors[slot];
  }

  /// Display labels never become archive metadata just by opening Rename.
  String get name => nameOverride ?? source?.names[slot] ?? 'Empty preset';
  String? get storedName => nameOverride ?? _originalName;
  String? get author => authorOverride ?? _originalAuthor;

  /// A custom label or credit makes a placeholder a populated entry.
  /// A source preset can have a default name and still contain a tone.
  bool get isPlaceholder =>
      source == null && nameOverride == null && authorOverride == null;

  /// Treat a freshly inserted blank and a saved default the same way.
  bool get isVacant =>
      nameOverride == null &&
      authorOverride == null &&
      (source == null || source!.emptySlots.contains(slot));

  /// Author is stored separately, so a rename never flattens the credit
  /// into the preset name in exported archives.
  String get label {
    final credit = author?.trim() ?? '';
    return credit.isEmpty ? name : '$name - $credit';
  }

  Map<int, int> get values => source?.presets[slot] ?? const {};
  Map<int, int>? get nativeValues => source?.nativeValues?[slot];
  int? get delayCode => nativeValues?[4] ?? source?.delayCodes?[slot];

  /// Edit either field without flattening the label or losing an earlier
  /// pending change to the other field. Returning to the original clears
  /// that override, including a credit added to a previously nil author.
  LibraryEntry renamed(String? name, {String? author}) {
    String? override(String? value, String? original) =>
        value == (original ?? '') ? null : value;
    final nextName = override(name ?? storedName, _originalName);
    final nextAuthor = override(author ?? this.author, _originalAuthor);
    if (nextName == nameOverride && nextAuthor == authorOverride) return this;
    return LibraryEntry._(
      source,
      slot,
      nameOverride: nextName,
      authorOverride: nextAuthor,
    );
  }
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

  /// Undo restores the displaced last entry along with the original order.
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
