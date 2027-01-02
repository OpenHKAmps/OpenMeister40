import 'package:material_ui/material_ui.dart';

import '../library/comparison.dart';
import '../library/generated_title.dart';
import 'bank_comparison.dart';
import '../storage/catalog.dart';
import '../storage/exchange.dart';
import 'catalogue.dart';
import 'import_memory.dart';
import 'legacy_import_dialog.dart';

/// Selecting a library returns to the front panel. Manage opens a staged
/// two-pane destination editor. Backups can only be edited as copies.
class Memories extends StatefulWidget {
  const Memories({
    super.key,
    required this.catalog,
    this.onReadFactory,
    this.appMemory,
    this.appSlot,
    this.onExportSelection = exportMemories,
  }) : assert((appMemory == null) == (appSlot == null));
  final Catalog catalog;
  final Future<bool> Function()? onReadFactory;
  final Future<bool> Function(BuildContext, List<Memory>) onExportSelection;

  /// The editor's APP selection when the Library was opened. Only this
  /// memory uses that slot. All others export their own saved active slot.
  final Memory? appMemory;
  final int? appSlot;

  @override
  State<Memories> createState() => _MemoriesState();
}

class _MemoriesState extends State<Memories> {
  Catalog get catalog => widget.catalog;
  bool _busy = false;
  bool _reordering = false;
  bool _selecting = false;
  final _selected = <String, Memory>{};
  late Memory? _appMemory = widget.appMemory;

  int _exportSlot(Memory row) => identical(row, _appMemory)
      ? widget.appSlot!
      : row.library.activePresetNumber;

  /// Resolve the displayed row before a dialog opens. A later reorder can
  /// move it, but replacement or deletion must invalidate the operation.
  CatalogRef _reference(Memory row) {
    final position = catalog.items.indexWhere((item) => identical(item, row));
    if (position < 0) throw StateError('Memory changed. Select it again.');
    return catalog.refAt(position);
  }

  Future<String?> _name(BuildContext context, String initial) async {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Preset memory'),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          // A title from a valid archive may exceed the new-name limit.
          maxLength: initial.characters.length.clamp(80, 1024),
          onChanged: (s) => value = s,
          onFieldSubmitted: (s) => Navigator.pop(dialog, s.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, value.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _reorder(int from, int to) async {
    if (_busy || _reordering || _selecting) return;
    _reordering = true;
    try {
      await catalog.reorder(from, to);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      _reordering = false;
    }
  }

  Future<void> _run(String action, [Memory? row]) async {
    if (_busy || _selecting) return;
    if (action == 'Move up' || action == 'Move down') {
      final from = catalog.items.indexOf(row!);
      final to = from + (action == 'Move up' ? -1 : 1);
      if (from >= 0 && to >= 0 && to < catalog.items.length) {
        await _reorder(from, to);
      }
      return;
    }
    setState(() => _busy = true);
    final library = row?.library;
    final navigator = Navigator.of(context);
    try {
      final ref = row == null ? null : _reference(row);
      switch (action) {
        case 'New':
        case 'Duplicate':
        case 'Rename':
          final name = await _name(
            context,
            library == null
                ? 'New memory'
                : action == 'Rename'
                ? library.name
                : availableTitle(
                    library.name,
                    catalog.items.map((item) => item.library.name),
                  ),
          );
          if (!mounted || name == null || name.isEmpty) return;
          if (action == 'Rename') {
            final renamed = await catalog.renameMemory(ref!, name);
            if (identical(_appMemory, row)) _appMemory = renamed;
          } else {
            await catalog.add(
              Memory(
                library?.copyWith(name: name, readOnly: false) ??
                    emptyLibrary(name),
              ),
            );
          }
        case 'Delete':
          final yes = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: Text('Delete ${library!.name}?'),
              content: const Text(
                'A read-only recovery copy will remain in the Library.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('Delete'),
                ),
              ],
            ),
          );
          if (mounted && yes == true) {
            await catalog.archive(catalog.indexOfRef(ref!));
          }
        case 'Compare with active':
          final current = catalog.current;
          final report = BankComparison.libraries(
            current.library,
            library!,
            firstDump: current.dump,
            secondDump: row!.dump,
          );
          await navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => ComparisonPage(comparison: report),
            ),
          );
        case 'Import':
          final memory = await chooseMemoryForImport(context);
          if (mounted && memory != null) await catalog.addImported(memory);
        case 'Export':
        case 'Export .gm40':
        case 'Export preset .gmp':
        case 'Export SysEx':
          await exportMemory(
            context,
            row!,
            raw: action == 'Export SysEx',
            textBank: action == 'Export .gm40',
            singleSlot: action == 'Export preset .gmp'
                ? _exportSlot(row)
                : null,
          );
        case 'Open':
        case 'Manage':
          final index = catalog.indexOfRef(ref!);
          if (catalog.index != index) await catalog.select(index);
          if (!identical(catalog.current, ref.memory)) {
            throw StateError('Memory changed. Select it again.');
          }
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            navigator.pop(action);
          }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _endSelection() {
    _selected.clear();
    _selecting = false;
  }

  String? _exportOnlyReason(Memory row) {
    if (identical(row, catalog.current) || identical(row, _appMemory)) {
      return 'Active • Export only';
    }
    if (row.backup) return 'Backup • Export only';
    if (row.library.readOnly) return 'Read only • Export only';
    return null;
  }

  int _deletionIndex(CatalogRef ref) {
    final position = catalog.indexOfRef(ref);
    if (_exportOnlyReason(ref.memory) != null) {
      throw StateError('Cannot delete an active or protected memory.');
    }
    return position;
  }

  Future<bool?> _reviewDeletion(List<CatalogRef> refs) {
    final titles = [
      for (final ref in refs)
        '${_deletionIndex(ref) + 1}. ${ref.memory.library.name}',
    ];
    return showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          refs.length == 1
              ? 'Delete 1 memory?'
              : 'Delete ${refs.length} memories?',
        ),
        content: Text(
          '${titles.join('\n')}\n\nA read-only recovery copy of each memory will remain in the Library.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text('Delete ${refs.length}'),
          ),
        ],
      ),
    );
  }

  Future<void> _runSelection(
    List<CatalogRef> refs, {
    required bool delete,
  }) async {
    if (_busy || !_selecting || refs.isEmpty) return;
    setState(() => _busy = true);
    var deleted = 0;
    try {
      if (delete) {
        if (await _reviewDeletion(refs) != true || !mounted) return;
        // Reject a stale review before the first write. Each archive shifts
        // positions, so resolve the original revision again before each call.
        refs.forEach(_deletionIndex);
        for (final ref in refs) {
          if (!mounted) return;
          await catalog.archive(_deletionIndex(ref));
          deleted++;
          _selected.remove(ref.key);
        }
      } else {
        refs.forEach(catalog.indexOfRef);
        final exported = await widget.onExportSelection(context, [
          for (final ref in refs) ref.memory,
        ]);
        if (!exported) return;
      }
      _endSelection();
    } catch (error) {
      if (mounted) {
        final progress = delete ? 'Deleted $deleted of ${refs.length}. ' : '';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$progress$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _selection(BuildContext context, Widget? child) {
    // Keys follow reorders. A replacement at the same key is never checked.
    final refs = List.generate(catalog.items.length, catalog.refAt);
    bool checked(CatalogRef ref) => identical(_selected[ref.key], ref.memory);
    final chosen = refs.where(checked).toList();
    final enabled = !_busy && chosen.isNotEmpty;
    final deletable = chosen.every(
      (ref) => _exportOnlyReason(ref.memory) == null,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text('${chosen.length} selected'),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => setState(_endSelection),
            child: const Text('Cancel'),
          ),
        ],
      ),
      body: ListView.builder(
        itemCount: refs.length,
        itemBuilder: (context, i) {
          final ref = refs[i];
          final reason = _exportOnlyReason(ref.memory);
          return CheckboxListTile(
            key: ValueKey(ref.key),
            title: Text(ref.memory.library.name),
            subtitle: reason == null ? null : Text(reason),
            value: checked(ref),
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    if (value == true) {
                      _selected[ref.key] = ref.memory;
                    } else {
                      _selected.remove(ref.key);
                    }
                  }),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
              onPressed: enabled && deletable
                  ? () => _runSelection(chosen, delete: true)
                  : null,
            ),
            TextButton.icon(
              icon: const Icon(Icons.ios_share),
              label: const Text('Export'),
              onPressed: enabled
                  ? () => _runSelection(chosen, delete: false)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Keep the editor behind this route until active selection is durable.
    canPop: !_busy && !_selecting,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !_busy && _selecting) setState(_endSelection);
    },
    child: ExcludeFocus(
      excluding: _busy,
      child: _selecting
          ? ListenableBuilder(listenable: catalog, builder: _selection)
          : _library(context),
    ),
  );

  Widget _library(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      centerTitle: true,
      titleSpacing: 4,
      title: const Text('Library'),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => setState(() => _selecting = true),
          child: const Text('Select'),
        ),
        IconButton(
          tooltip: 'Preset catalogue',
          icon: const Icon(Icons.library_music_outlined),
          onPressed: _busy
              ? null
              : () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => BankCatalogue(
                      catalog: catalog,
                      onReadFactory: widget.onReadFactory,
                    ),
                  ),
                ),
        ),
        IconButton(
          tooltip: 'New memory',
          icon: const Icon(Icons.add),
          onPressed: () => _run('New'),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        children: [
          TextButton.icon(
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Import'),
            onPressed: () => _run('Import'),
          ),
          if (showLegacyImport)
            IconButton(
              tooltip: 'Import earlier libraries',
              icon: const Icon(Icons.folder_copy_outlined),
              onPressed: _busy
                  ? null
                  : () => importOlderLibraries(context, catalog),
            ),
          TextButton.icon(
            icon: const Icon(Icons.ios_share),
            label: const Text('Export'),
            onPressed: () => _run('Export', catalog.current),
          ),
          TextButton(
            onPressed: () => _run('Manage', catalog.current),
            child: const Text('Manage'),
          ),
        ],
      ),
    ),
    body: ListenableBuilder(
      listenable: catalog,
      builder: (context, _) {
        final rows = catalog.items;
        return ReorderableListView.builder(
          itemCount: rows.length,
          buildDefaultDragHandles: false,
          onReorderItem: _reorder,
          itemBuilder: (context, i) {
            final row = rows[i];
            return ListTile(
              key: ObjectKey(row),
              shape: const Border(bottom: BorderSide(color: Color(0xff264874))),
              leading: ReorderableDragStartListener(
                index: i,
                child: Tooltip(
                  message: 'Drag to reorder ${row.library.name}',
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      i == catalog.index ? Icons.check : Icons.drag_handle,
                      color: i == catalog.index ? Colors.blue : Colors.white54,
                    ),
                  ),
                ),
              ),
              title: Text(row.library.name),
              subtitle: row.backup
                  ? const Text('Backup • read only')
                  : row.library.readOnly
                  ? const Text('Read only')
                  : null,
              onTap: () => _run('Open', row),
              trailing: PopupMenuButton<String>(
                enabled: !_busy,
                icon: const Icon(Icons.more_horiz, color: Colors.blue),
                onSelected: (value) => _run(value, row),
                itemBuilder: (_) => [
                  for (final action in [
                    'Manage',
                    'Duplicate',
                    if (i != catalog.index) 'Compare with active',
                    if (i > 0) 'Move up',
                    if (i + 1 < rows.length) 'Move down',
                    if (!row.backup && !row.library.readOnly) 'Rename',
                    if (!row.backup && !row.library.readOnly) 'Delete',
                    'Export',
                    'Export .gm40',
                    'Export preset .gmp',
                    if (row.dump != null) 'Export SysEx',
                  ])
                    PopupMenuItem(
                      value: action,
                      child: action == 'Export preset .gmp'
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(action),
                                Text(
                                  'Saved slot ${_exportSlot(row) + 1}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            )
                          : Text(action),
                    ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}
