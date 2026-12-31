import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../storage/catalog.dart';
import '../storage/legacy_import.dart';

/// Only the two desktop products whose catalogs moved need this workflow.
bool get showLegacyImport =>
    supportsLegacyImport &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

/// Present the old location as a hint only. The picker supplies all access.
Future<void> importOlderLibraries(BuildContext context, Catalog catalog) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ImportDialog(catalog),
    );

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(this.catalog);
  final Catalog catalog;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  bool _busy = false;
  String? _message;
  bool _failed = false;

  Future<void> _choose() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = await getDirectoryPath(confirmButtonText: 'Import');
      if (!mounted || path == null) return;
      final result = await importLegacyFolder(widget.catalog, path);
      _message = result.summary;
    } on FormatException catch (error) {
      _failed = true;
      _message = error.message;
    } on StateError catch (error) {
      _failed = true;
      _message = error.message;
    } catch (_) {
      _failed = true;
      _message =
          'Check folder access and available storage, then try again. '
          'Any libraries already copied will be skipped.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    final message = _message;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          message == null
              ? 'Import earlier libraries'
              : _failed
              ? 'Import stopped'
              : 'Import complete',
        ),
        content: SizedBox(
          width: 440,
          child: message != null
              ? Text(message)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Choose the memories folder from the earlier Deluxe 40 app. '
                      'New libraries are copied here. Your current selection, '
                      'edits and original files stay unchanged.',
                    ),
                    const SizedBox(height: 12),
                    Text(
                      mac ? 'In the picker, press ⇧⌘G and paste this path.' : 'In the picker, press Ctrl+L and enter the usual path.',
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      mac
                          ? '~/Library/Containers/org.glasshead.glasshead/Data/Library/Application Support/org.glasshead.glasshead/memories'
                          : '~/.local/share/org.glasshead.glasshead/memories',
                    ),
                    if (!mac)
                      const Text(
                        'If needed, check XDG_DATA_HOME or the older glasshead folder.',
                      ),
                    const SizedBox(height: 12),
                    const Text(
                      'Resolve unfinished transfers in the old app first. '
                      'Transfer journals are excluded. Nothing is sent to the amplifier.',
                    ),
                    if (_busy) const LinearProgressIndicator(),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(message == null ? 'Cancel' : 'Done'),
          ),
          if (message == null)
            FilledButton(
              onPressed: _busy ? null : _choose,
              child: const Text('Choose folder'),
            ),
        ],
      ),
    );
  }
}
