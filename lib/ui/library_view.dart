import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
import '../library/comparison.dart' show formatNativeLevel;
import '../library/draft.dart';
import '../library/generated_title.dart';

export '../library/draft.dart' show LibraryEntry, LibrarySource, LibrarySave;

part 'library_actions.dart';

// The original 1024 x 748 app area has three 44-point headers and
// fourteen visible rows. The status bar belongs to the operating system.
const _rowHeight = 44.0;
const _blue = Color(0xff238aff);
const _line = Border(bottom: BorderSide(color: Color(0xff8190b3), width: 0.8));
const _white = TextStyle(
  fontSize: 17,
  letterSpacing: -0.4,
  fontWeight: FontWeight.w400,
  color: Colors.white,
);

/// Offline, two-column preset manager. A source is always a snapshot.
/// The destination is a draft until Save, so a failed drag never changes
/// the underlying memory. Give this view a new key after changing memories.
class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.names,
    this.originalNames,
    this.emptySlots = const {},
    required this.presets,
    this.nativeValues,
    this.delayCodes,
    required this.selected,
    required this.onSelect,
    this.onSave,
    required this.onImport,
    required this.onExport,
    required this.onClose,
    this.onManage,
    this.activeIndex,
    this.parameterDefinitions,
    this.onCommit,
    this.title = 'Library',
    this.sources = const [],
    this.authors = const [],
  }) : assert(names.length == presets.length),
       assert(originalNames == null || originalNames.length == presets.length),
       assert(nativeValues == null || nativeValues.length == presets.length),
       assert(onCommit == null || activeIndex != null),
       assert(onSave != null || onCommit != null);

  final List<String> names;

  /// Nullable archive titles aligned with the displayed [names].
  final List<String?>? originalNames;
  final Set<int> emptySlots;
  final List<String?> authors;
  final List<Map<int, int>> presets;

  /// Original preset fields aligned with [presets] for exact comparisons.
  final List<Map<int, int>>? nativeValues;
  final List<int>? delayCodes;
  final List<LibrarySource> sources;
  final int selected;
  final String title;
  final ValueChanged<int> onSelect;
  final Future<bool> Function(List<LibraryEntry>)? onSave;
  final VoidCallback onImport;
  final VoidCallback onExport;
  final VoidCallback onClose;
  final VoidCallback? onManage;
  final int? activeIndex;
  final Map<int, AmpParameter>? parameterDefinitions;
  final Future<bool> Function(LibrarySave)? onCommit;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

enum _Choice { save, discard }

enum _Action {
  rename('Rename'),
  duplicate('Duplicate'),
  above('Insert above'),
  below('Insert below'),
  empty('Empty'),
  delete('Delete'),
  compare('Compare'),
  move('Move to…'),
  copy('Copy to…');

  const _Action(this.label);
  final String label;
}

typedef _Drag = ({LibraryEntry entry, int? from});
typedef _SavePlan = List<({LibrarySource bank, LibrarySave request})>;

class _LibraryViewState extends State<LibraryView> {
  late final _original = LibrarySource(
    title: widget.title,
    index: widget.activeIndex,
    activePresetNumber: widget.selected,
    names: widget.names,
    originalNames: widget.originalNames,
    emptySlots: widget.emptySlots,
    authors: widget.authors,
    presets: widget.presets,
    nativeValues: widget.nativeValues,
    delayCodes: widget.delayCodes,
  );
  late final _workspace = DraftWorkspace(_original);
  late final _banks = _snapshotBanks();

  List<LibrarySource> _snapshotBanks() {
    final banks = [_original, ...widget.sources];
    if (widget.onCommit != null) {
      final indexes = banks.map((bank) => bank.index).toSet();
      if (indexes.contains(null) || indexes.length != banks.length) {
        throw ArgumentError(
          'Every source requires a unique original memory index.',
        );
      }
    }
    return List.unmodifiable(banks);
  }

  LibraryDraft get _draft => _workspace.current;
  late LibrarySource _source = _banks.length > 1 ? _banks[1] : _original;
  bool get _dirty => _workspace.pending.isNotEmpty;
  final _left = ScrollController();
  final _right = ScrollController();
  String _query = '';
  bool _searching = false;
  bool _showSource = false;
  bool _showTools = false;
  LibraryEntry? _picked;

  @override
  void dispose() {
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  bool _saving = false;

  Future<bool> _confirm(String title, String message, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(action),
              ),
            ],
          ),
        ) ==
        true;
  }

  String? _overwriteDetails(_SavePlan plan) {
    if (widget.onCommit == null) return null;
    final writes = plan.where((step) => !step.request.activateOnly);
    if (!writes.any((step) => step.request.index != null)) return null;
    final description = writes
        .map((step) {
          final index = step.request.index;
          return index == null
              ? 'Create “${step.request.title}”'
              : 'Update #${index + 1} “${step.request.title}”';
        })
        .join('\n');
    return '$description\n\nUpdated memories will replace their stored presets on this device. The amplifier is unaffected.';
  }

  Future<bool> _save({String? saveAs}) async {
    if (_saving) return false;
    final plan = _workspace.plan(saveAs: saveAs);
    final details = _overwriteDetails(plan);
    if (details != null &&
        (!await _confirm('Save local memories?', details, 'Save changes') ||
            !mounted)) {
      return false;
    }
    return _commitPlan(plan);
  }

  // Both dialogs review a snapshot. Commit only that plan, leaving catalog
  // revision checks to the same onCommit callback in both paths.
  Future<bool> _commitPlan(_SavePlan plan) async {
    if (_saving) return false;
    final commit = widget.onCommit;
    setState(() => _saving = true);
    try {
      if (commit == null) {
        return !_dirty || await widget.onSave!(_draft.entries);
      }
      final completed = <String>[];
      for (final step in plan) {
        final ok = await commit(step.request);
        if (!mounted) return false;
        if (!ok) {
          if (completed.isNotEmpty) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(
                  'Saved ${completed.join(", ")}. Remaining edits are still pending.',
                ),
              ),
            );
          }
          return false;
        }
        _workspace.committed(step.bank);
        completed.add(step.request.title);
      }
      return true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _finish() async {
    final close = widget.onClose;
    if (await _save()) close();
  }

  Future<String?> _nameMemory(String title, String initial) =>
      showDialog<String>(
        context: context,
        builder: (_) =>
            _EntryDialog(title: title, initial: initial, memory: true),
      );

  Future<void> _saveAs() async {
    final name = await _nameMemory(
      'Save As',
      availableTitle(_workspace.active.title, [
        for (final bank in [..._banks, ..._workspace.newBanks]) bank.title,
      ]),
    );
    if (name == null || !mounted) return;
    final close = widget.onClose;
    if (await _save(saveAs: name)) close();
  }

  Future<void> _navigate(
    VoidCallback action, {
    bool discard = false,
    bool activate = false,
  }) async {
    if (_saving) return;
    if (_dirty) {
      final plan = _workspace.plan();
      final details = discard ? null : _overwriteDetails(plan);
      final choice = await showDialog<_Choice>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(discard ? 'Discard changes?' : 'Save changes?'),
          content: Text(
            details ??
                'Unsaved memories\n${_workspace.pending.map((b) => b.title).join("\n")}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            if (!(activate &&
                _workspace.active.index == null &&
                widget.onCommit != null))
              TextButton(
                onPressed: () => Navigator.pop(context, _Choice.discard),
                child: const Text('Discard'),
              ),
            if (!discard)
              TextButton(
                onPressed: () => Navigator.pop(context, _Choice.save),
                child: const Text('Save'),
              ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == _Choice.save) {
        if (!await _commitPlan(plan)) return;
        activate = false;
      }
    }
    if (activate &&
        widget.onCommit != null &&
        _workspace.active.index != null) {
      setState(() => _saving = true);
      try {
        if (!await widget.onCommit!(
          LibrarySave(
            index: _workspace.active.index,
            title: _workspace.active.title,
            entries: _draft.entries,
            activateOnly: true,
          ),
        )) {
          return;
        }
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }
    if (mounted) action();
  }

  Future<void> _insert(int index, LibraryEntry item) async {
    final last = _draft.entries.last;
    if (!last.isVacant) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Shift presets down?'),
          content: Text(
            'This removes the last preset, “${last.label}”, from the draft.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Insert'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() => _draft.insert(index, item));
  }

  Future<void> _action(_Action action, int index) async {
    final item = _draft.entries[index];
    switch (action) {
      case _Action.rename:
        final edited = await showDialog<LibraryEntry>(
          context: context,
          builder: (_) => _RenameDialog(item),
        );
        if (!mounted || edited == null || identical(edited, item)) return;
        setState(() => _draft.replace(index, edited));
      case _Action.move:
      case _Action.copy:
        final value = await showDialog<String>(
          context: context,
          builder: (_) => _EntryDialog(
            title: action.label,
            initial: '',
            slots: _draft.entries.length,
          ),
        );
        if (!mounted || value == null) return;
        final to = int.parse(value) - 1;
        if (to == index) return;
        if (action == _Action.move) {
          setState(() => _draft.move(index, to));
        } else {
          await _copyInto(to, item);
        }
      case _Action.duplicate:
        final title = item.storedName;
        final copy = title == null || title.trim().isEmpty
            ? item
            : item.renamed(generatedTitle(title, suffix: ' - Copy'));
        await _insert(index + 1, copy);
      case _Action.above:
        await _insert(index, const LibraryEntry.empty());
      case _Action.below:
        await _insert(index + 1, const LibraryEntry.empty());
      case _Action.empty:
      case _Action.delete:
        final deleting = action == _Action.delete;
        final effect = deleting
            ? 'The following presets will shift up.'
            : 'This slot will become empty.';
        if (!await _confirm(
              '${action.label} preset ${index + 1}?',
              '“${item.label}” will leave the draft. $effect',
              action.label,
            ) ||
            !mounted) {
          return;
        }
        setState(() {
          if (deleting) {
            _draft.delete(index);
          } else {
            _draft.replace(index, const LibraryEntry.empty());
          }
        });
      case _Action.compare:
        await showDialog<void>(
          context: context,
          builder: (_) => _Comparison(
            left: _picked ?? _source.entry(index),
            right: item,
            definitions: widget.parameterDefinitions ?? byCc,
          ),
        );
    }
  }

  Future<void> _copyInto(int index, LibraryEntry item) async {
    final draft = _draft;
    final old = draft.entries[index];
    if (!old.isVacant) {
      final replace = await _confirm(
        'Replace preset ${index + 1}?',
        'Replace “${old.label}” with “${item.label}” in this draft?',
        'Replace',
      );
      if (!mounted ||
          !replace ||
          draft != _draft ||
          draft.entries[index] != old) {
        return;
      }
    }
    setState(() {
      draft.replace(index, item);
      _picked = null;
    });
  }

  Future<void> _drop(int index, _Drag drag) async {
    final from = drag.from;
    if (from == null) return _copyInto(index, drag.entry);
    setState(() {
      _draft.move(from, index);
      _picked = null;
    });
  }

  void _tap(int index, bool source, bool narrow) {
    if (source) {
      setState(() {
        _picked = _source.entry(index);
        if (narrow) {
          _showSource = false;
          _query = '';
          _searching = false;
        }
      });
    } else if (_picked case final item?) {
      _drop(index, (entry: item, from: null));
    } else {
      final select = widget.onSelect;
      _navigate(() => select(index), activate: true);
    }
  }

  Widget _heading(bool source) {
    final child = Container(
      height: _rowHeight,
      decoration: const BoxDecoration(border: _line),
      child: Row(
        children: [
          Expanded(
            child: Text(
              source ? 'Choose source…' : 'Choose destination…',
              style: _white.copyWith(color: _blue),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(
            width: 44,
            child: Icon(Icons.chevron_right, color: _blue),
          ),
        ],
      ),
    );
    if (!source && widget.onCommit == null) {
      return InkWell(
        onTap: widget.onManage == null
            ? null
            : () => _navigate(widget.onManage!),
        child: child,
      );
    }
    if (!source) {
      return PopupMenuButton<Object>(
        tooltip: 'Choose destination',
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'new', child: Text('Empty memory')),
          for (final bank in [..._banks, ..._workspace.newBanks])
            CheckedPopupMenuItem<Object>(
              value: bank,
              checked: _workspace.active == bank,
              enabled: !bank.readOnly,
              child: Text(
                '${bank.title}${bank.readOnly
                    ? " (read only)"
                    : _workspace.changed(bank)
                    ? " •"
                    : ""}',
              ),
            ),
        ],
        onSelected: (choice) async {
          if (choice is LibrarySource) {
            _workspace.select(choice);
          } else {
            final name = await _nameMemory('New memory', 'Empty memory');
            if (!mounted || name == null) return;
            _workspace.create(name);
          }
          setState(() {
            _picked = null;
            if (_right.hasClients) _right.jumpTo(0);
          });
        },
        child: child,
      );
    }
    return PopupMenuButton<LibrarySource>(
      tooltip: 'Choose source',
      itemBuilder: (_) => [
        for (final bank in _banks)
          CheckedPopupMenuItem(
            value: bank,
            checked: _source == bank,
            child: Text(bank.title),
          ),
      ],
      onSelected: (bank) => setState(() {
        _source = bank;
        _picked = null;
        if (_left.hasClients) _left.jumpTo(0);
      }),
      child: child,
    );
  }

  Widget _pane(bool source, bool narrow, bool compact) {
    final bank = source ? _source : _workspace.active;
    final indices = [
      for (var i = 0; i < bank.names.length; i++)
        if (_query.isEmpty ||
            '${i + 1}. ${source ? bank.entry(i).label : _draft.entries[i].label}'
                .toLowerCase()
                .contains(_query))
          i,
    ];
    final scroll = source ? _left : _right;
    return Column(
      key: ValueKey(source),
      children: [
        if (!compact)
          Container(
            color: const Color(0xff060608),
            height: _rowHeight,
            child: Center(
              child: Text(
                bank.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _white.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        if (!compact)
          Padding(
            padding: const EdgeInsets.only(left: 15),
            child: _heading(source),
          ),
        Expanded(
          child: indices.isEmpty
              ? const Center(child: Text('No matching presets'))
              : Material(
                  color: Colors.black,
                  clipBehavior: Clip.hardEdge,
                  child: Scrollbar(
                    controller: scroll,
                    child: ListView.builder(
                      controller: scroll,
                      itemCount: indices.length,
                      itemExtent: _rowHeight,
                      itemBuilder: (context, i) {
                        final index = indices[i];
                        final entry = source
                            ? bank.entry(index)
                            : _draft.entries[index];
                        final selected = source
                            ? _picked?.slot == index && _picked?.source == bank
                            : widget.selected == index;
                        return Padding(
                          padding: const EdgeInsets.only(left: 15),
                          child: _PresetRow(
                            key: ValueKey(
                              '${source ? "source" : "destination"}-$index',
                            ),
                            index: index,
                            entry: entry,
                            selected: selected,
                            last: index == bank.names.length - 1,
                            expanded: _showTools,
                            onTap: () => _tap(index, source, narrow),
                            onAction: source
                                ? null
                                : (action) => _action(action, index),
                            onDrop: (drag) => _drop(index, drag),
                          ),
                        );
                      },
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _toolbar(bool narrow) {
    return Row(
      children: [
        if (narrow)
          IconButton(
            tooltip: _showSource ? 'Destination' : 'Source',
            onPressed: () => setState(() => _showSource = !_showSource),
            icon: Icon(_showSource ? Icons.arrow_forward : Icons.arrow_back),
          ),
        IconButton(
          tooltip: 'Import',
          onPressed: () => _navigate(widget.onImport),
          icon: const Icon(Icons.file_open_outlined),
        ),
        IconButton(
          tooltip: 'Export',
          onPressed: () => _navigate(widget.onExport, activate: true),
          icon: const Icon(Icons.ios_share),
        ),
        if (widget.onCommit != null)
          IconButton(
            tooltip: 'Save As',
            onPressed: _saveAs,
            icon: const Icon(Icons.save_as_outlined),
          ),
        const Spacer(),
        IconButton(
          tooltip: 'Undo',
          onPressed: _draft.dirty ? () => setState(_draft.undo) : null,
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: 'Search',
          onPressed: () => setState(() {
            _searching = !_searching;
            _query = '';
          }),
          icon: Icon(_searching ? Icons.close : Icons.search),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _navigate(widget.onClose);
      },
      child: ExcludeFocus(
        excluding: _saving,
        child: AbsorbPointer(
          absorbing: _saving,
          child: Material(
            color: Colors.black,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, size) {
                  final narrow = size.maxWidth < 620;
                  // Leave room for at least one result above a landscape
                  // software keyboard. The normal headings return on dismissal.
                  final compact = size.maxHeight < 300;
                  return IconTheme(
                    data: const IconThemeData(color: _blue),
                    child: Column(
                      children: [
                        if (!compact || !_searching)
                          _ManageBar(
                            narrow: narrow,
                            expanded: _showTools,
                            onToggleTools: () =>
                                setState(() => _showTools = !_showTools),
                            onDiscard: () =>
                                _navigate(widget.onClose, discard: true),
                            onSave: _finish,
                          ),
                        if (_searching)
                          TextField(
                            autofocus: true,
                            style: _white,
                            decoration: InputDecoration(
                              hintText: compact && _picked != null
                                  ? 'Paste “${_picked!.name}”'
                                  : 'Search presets',
                              prefixIcon: compact && _picked != null
                                  ? TextButton.icon(
                                      onPressed: () =>
                                          setState(() => _picked = null),
                                      icon: const Icon(Icons.content_paste_off),
                                      label: const Text('Cancel'),
                                    )
                                  : const Icon(Icons.search),
                              suffixIcon: compact
                                  ? IconButton(
                                      tooltip: 'Close search',
                                      onPressed: () => setState(() {
                                        _searching = false;
                                        _query = '';
                                      }),
                                      icon: const Icon(Icons.close),
                                    )
                                  : null,
                            ),
                            onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase(),
                            ),
                          ),
                        if ((!compact || !_searching) && _picked != null)
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Tap destination to copy “${_picked!.name}”',
                                  style: _white,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              TextButton(
                                onPressed: () => setState(() => _picked = null),
                                child: const Text('Cancel'),
                              ),
                            ],
                          ),
                        Expanded(
                          child: narrow
                              ? _pane(_showSource, true, compact)
                              : Row(
                                  children: [
                                    Expanded(
                                      child: _pane(true, false, compact),
                                    ),
                                    Expanded(
                                      child: _pane(false, false, compact),
                                    ),
                                  ],
                                ),
                        ),
                        if ((narrow || _showTools || _searching || compact) &&
                            (!compact || !_searching))
                          _toolbar(narrow),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    super.key,
    required this.index,
    required this.entry,
    required this.selected,
    required this.last,
    required this.expanded,
    required this.onTap,
    required this.onAction,
    required this.onDrop,
  });

  final int index;
  final LibraryEntry entry;
  final bool selected;
  final bool last;
  final bool expanded;
  final VoidCallback onTap;
  final ValueChanged<_Action>? onAction;
  final ValueChanged<_Drag> onDrop;

  @override
  Widget build(BuildContext context) {
    final source = onAction == null;
    final label = '${index + 1}. ${entry.label}';
    final child = Row(
      children: [
        Expanded(
          child: Semantics(
            selected: selected,
            button: true,
            child: InkWell(
              onTap: onTap,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  style: _white,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
        if (!source)
          _ActionButton(
            slot: index,
            last: last,
            onSelected: onAction!,
            expanded: expanded,
          ),
      ],
    );
    final drag = (entry: entry, from: source ? null : index);
    final feedback = Material(
      elevation: 8,
      color: const Color(0xee1158a7),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.all(10),
        child: Text(
          label,
          style: _white,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.iOS ||
      TargetPlatform.android ||
      TargetPlatform.fuchsia => true,
      _ => false,
    };
    final draggable = mobile
        ? LongPressDraggable<_Drag>(
            data: drag,
            feedback: feedback,
            child: child,
          )
        : Draggable<_Drag>(data: drag, feedback: feedback, child: child);
    return DragTarget<_Drag>(
      onWillAcceptWithDetails: (details) =>
          !source && details.data.from != index,
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, hovering, _) => Ink(
        decoration: BoxDecoration(
          color: hovering.isNotEmpty
              ? const Color(0xff155cac)
              : source && selected
              ? const Color(0xff0b213d)
              : Colors.black,
          border: _line,
        ),
        child: draggable,
      ),
    );
  }
}

/// Keep the title and the credit independent. In particular, an empty title
/// field may represent either a nil archive reference or a stored blank.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.entry);
  final LibraryEntry entry;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  final _form = GlobalKey<FormState>();
  late final _initialName = widget.entry.storedName ?? '';
  late final _initialAuthor = widget.entry.author ?? '';
  late String _name = _initialName;
  late String _author = _initialAuthor;

  String? _validate(String? text) =>
      (text?.length ?? 0) > 1024 ? 'Use at most 1,024 UTF-16 units' : null;

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      widget.entry.renamed(
        _name == _initialName ? null : _name.trim(),
        author: _author == _initialAuthor ? null : _author.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: _initialName,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Preset name',
              hintText: _initialName.isEmpty ? widget.entry.name : null,
            ),
            onChanged: (text) => _name = text,
            validator: (text) {
              if (_initialName.trim().isNotEmpty &&
                  (text ?? '').trim().isEmpty) {
                return 'Enter a name';
              }
              return _validate(text);
            },
          ),
          TextFormField(
            initialValue: _initialAuthor,
            decoration: const InputDecoration(labelText: 'Author'),
            onChanged: (text) => _author = text,
            onFieldSubmitted: (_) => _submit(),
            validator: _validate,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _submit, child: const Text('Apply')),
    ],
  );
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({
    required this.title,
    required this.initial,
    this.slots,
    this.memory = false,
  });
  final bool memory;
  final String title;
  final String initial;
  final int? slots;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  late String _value = widget.initial;

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _value.trim());
  }

  @override
  Widget build(BuildContext context) {
    final slots = widget.slots;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Form(
        key: _form,
        child: TextFormField(
          initialValue: widget.initial,
          maxLength: widget.memory
              ? widget.initial.characters.length.clamp(80, 1024)
              : null,
          autofocus: true,
          keyboardType: slots == null
              ? TextInputType.text
              : TextInputType.number,
          decoration: InputDecoration(
            labelText: slots == null ? 'Memory name' : 'Destination (1–$slots)',
          ),
          onChanged: (text) => _value = text,
          onFieldSubmitted: (_) => _submit(),
          validator: (text) {
            final value = text?.trim() ?? '';
            if (slots == null) return value.isEmpty ? 'Enter a name' : null;
            final n = int.tryParse(value);
            return n == null || n < 1 || n > slots
                ? 'Enter a slot from 1 to $slots'
                : null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Apply')),
      ],
    );
  }
}

/// Compare in native units only when both snapshots have them. The CC
/// projection already splits modulation into type and all 64 rate steps.
class _Comparison extends StatelessWidget {
  const _Comparison({
    required this.left,
    required this.right,
    required this.definitions,
  });
  final Map<int, AmpParameter> definitions;
  final LibraryEntry left;
  final LibraryEntry right;

  bool get _nativeDelay => left.delayCode != null && right.delayCode != null;

  bool _nativeLevel(int cc) =>
      nativeLevelFields.contains(cc) &&
      left.nativeValues?[cc] != null &&
      right.nativeValues?[cc] != null;

  bool _different(int cc) {
    if (cc == 4 && _nativeDelay) return left.delayCode != right.delayCode;
    if (_nativeLevel(cc)) {
      return left.nativeValues![cc] != right.nativeValues![cc];
    }
    return left.values[cc] != right.values[cc];
  }

  String _display(int cc, LibraryEntry entry) {
    if (cc == 4 && _nativeDelay) {
      return '${delayMsForCode(entry.delayCode!).round()} ms';
    }
    if (_nativeLevel(cc)) return formatNativeLevel(entry.nativeValues![cc]!);
    final raw = entry.values[cc];
    if (raw == null) return '—';
    final formatted = definitions[cc]?.display(raw);
    return formatted == null || formatted == '$raw'
        ? '$raw'
        : '$formatted ($raw)';
  }

  @override
  Widget build(BuildContext context) {
    final changed = {
      ...left.values.keys,
      ...right.values.keys,
    }.where(_different).toList()..sort();
    return AlertDialog(
      title: const Text('Compare'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${left.name} → ${right.name}'),
          const Divider(),
          if (changed.isEmpty)
            const Text('No differences in compared controls'),
          for (final cc in changed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${definitions[cc]?.label ?? "CC $cc"}   ${_display(cc, left)} → ${_display(cc, right)}',
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
