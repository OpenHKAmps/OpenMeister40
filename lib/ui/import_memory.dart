import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../library/codec.dart';
import '../storage/catalog.dart';
import '../storage/exchange.dart';

/// Manual Library imports can convert a GM36 bank. Keep platform file-open
/// events and automatic catalog recovery on the strict Deluxe decoder.
Future<Memory?> chooseMemoryForImport(
  BuildContext context, {
  Future<XFile?> Function() pick = openFile,
}) async {
  final file = await pick();
  if (file == null || !context.mounted) return null;
  const limit = 4 * 1024 * 1024;
  if (await file.length() > limit) {
    throw const FormatException('Memory exceeds 4 MiB');
  }
  final bytes = await file.readAsBytes();
  if (!context.mounted) return null;
  if (!file.name.toLowerCase().endsWith('.gm36memory')) {
    return decodeMemoryDocument(bytes, file.name);
  }
  if (bytes.isEmpty || bytes.length > limit) {
    throw const FormatException('Expected a nonempty memory up to 4 MiB');
  }
  final library = Gm40Library.fromGm36Memory(bytes);
  final approved = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Import a GrandMeister 36 library?'),
      scrollable: true,
      content: Text(
        'Create a Deluxe 40 copy of “${library.name}” with all 128 presets. '
        'The original file and the amp stay unchanged.\n\n'
        'Power Soak positions carry over. On the Deluxe 40, 18 W becomes '
        '20 W and 36 W becomes 40 W. Speaker Off, 1 W and 5 W stay the same.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Import copy'),
        ),
      ],
    ),
  );
  return approved == true && context.mounted ? Memory(library) : null;
}
