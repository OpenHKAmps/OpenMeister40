import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart' show byCc;
import '../protocol/transfer.dart';

/// Compact one-based ranges for a sorted list of zero-based AMP slots.
String formatAmpSlots(List<int> slots) {
  if (slots.isEmpty) return 'None';
  final ranges = <String>[];
  for (var i = 0; i < slots.length; i++) {
    final first = slots[i] + 1;
    while (i + 1 < slots.length && slots[i + 1] == slots[i] + 1) {
      i++;
    }
    final last = slots[i] + 1;
    ranges.add(first == last ? '$first' : '$first–$last');
  }
  return ranges.join(', ');
}

/// The confirmation and MIDI permit read the same frozen preset records.
/// The parent dialog scrolls the list and keeps Cancel and Store/Restore visible.
class TransferReview extends StatelessWidget {
  const TransferReview({
    super.key,
    required this.plan,
    required this.label,
    required this.route,
    required this.onCompare,
  });

  final TransferPlan plan;
  final String label;
  final String route;
  final VoidCallback onCompare;

  String _power(int value) =>
      value == 0 ? 'Speaker Off' : byCc[30]!.display(value);

  String _slot(int slot) =>
      '#${slot + 1} · ${slot ~/ 4 + 1}${"ABCD"[slot % 4]}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changes = plan.powerChanges;
    final count = plan.slots.length;
    return SizedBox(
      width: 444,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleMedium),
          Text(
            count == 1
                ? 'Replace AMP preset ${_slot(plan.slots.single)}.'
                : 'Replace AMP slots ${formatAmpSlots(plan.slots)}.',
          ),
          const Text('A verified backup is in Library.'),
          const SizedBox(height: 8),
          Text(route, style: theme.textTheme.bodySmall),
          TextButton(
            onPressed: onCompare,
            child: const Text('Review individual changes'),
          ),
          const SizedBox(height: 8),
          if (changes.isEmpty)
            const Text('Power Soak settings stay unchanged.')
          else
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Power Soak changes (${changes.length})',
                    style: theme.textTheme.titleSmall,
                  ),
                  const Text(
                    'Recall uses these levels when Global Power Soak is off.',
                  ),
                  const SizedBox(height: 8),
                  for (final entry in changes.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        children: [
                          Text(_slot(entry.key)),
                          Text(
                            '${_power(entry.value.before)} → ${_power(entry.value.after)}',
                            semanticsLabel:
                                '${_power(entry.value.before)} to ${_power(entry.value.after)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
