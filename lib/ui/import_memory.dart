import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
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
      content: _ImportSummary(name: library.name, readOnly: library.readOnly),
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

/// Only the two upper Power Soak positions change their wattage labels.
/// Read both sets from the same amp definitions as the editor controls.
class _ImportSummary extends StatelessWidget {
  const _ImportSummary({required this.name, required this.readOnly});

  final String name;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final source = AmpParameter.powerSoak36.choices;
    final target = byCc[30]!.choices;
    final copy = readOnly ? 'a read-only library' : 'a new library';

    Widget change(String from, String to) => Semantics(
      label: '$from becomes $to',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(from, textAlign: TextAlign.center)),
            Icon(Icons.arrow_forward, size: 18, color: colors.onSurfaceVariant),
            Expanded(
              child: Text(
                to,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return SizedBox(
      width: 444,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'Add '),
                TextSpan(
                  text: '“$name”',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: ' as $copy with all 128 presets.'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Power Soak changes', style: theme.textTheme.titleSmall),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'GM36',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Text(
                        'Deluxe 40',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),
                for (var i = 0; i < source.length; i++)
                  if (source[i] != target[i]) change(source[i], target[i]),
                const Divider(height: 18),
                const Text('Speaker Off, 1 W and 5 W stay the same.'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('Your original file and amp settings stay unchanged.'),
        ],
      ),
    );
  }
}
