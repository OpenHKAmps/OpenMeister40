import 'package:material_ui/material_ui.dart';

import '../library/comparison.dart';

/// Read-only. No references to a session, route or mutable catalog.
class ComparisonPage extends StatefulWidget {
  const ComparisonPage({super.key, required this.comparison});
  final BankComparison comparison;
  @override
  State<ComparisonPage> createState() => _ComparisonPageState();
}

class _ComparisonPageState extends State<ComparisonPage> {
  String query = '';

  String _bankAddress(int slot) => '${1 + slot ~/ 4}${"ABCD"[slot % 4]}';

  @override
  Widget build(BuildContext context) {
    final report = widget.comparison;
    final rows = report.changes.where((row) {
      final label =
          '${row.slot + 1} ${_bankAddress(row.slot)} ${row.title} ${row.fields.map((f) => '${f.field} ${f.before} ${f.after}').join(' ')}';
      return label.toLowerCase().contains(query);
    }).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Compare memories')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${report.before} to ${report.after}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text('${report.changes.length} of 128 slots differ'),
                        const Text(
                          'Compares amp values and available names and authors. Reserved bits require two raw banks.',
                        ),
                        TextField(
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Slot, bank, name or control',
                          ),
                          onChanged: (s) =>
                              setState(() => query = s.trim().toLowerCase()),
                        ),
                        if (rows.isEmpty && query.isNotEmpty)
                          const Text('No matching slots'),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final bank = _bankAddress(row.slot);
                    return ExpansionTile(
                      key: PageStorageKey<int>(row.slot),
                      initiallyExpanded: rows.length == 1,
                      title: Text('${row.slot + 1} · $bank   ${row.title}'),
                      subtitle: Text(
                        row.fields.map((f) => f.field).join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      children: [
                        // SelectableText's internal scroll view would read the
                        // tile's saved expansion flag as a scroll offset.
                        SelectionArea(
                          child: Column(
                            children: [
                              for (final field in row.fields)
                                ListTile(
                                  dense: true,
                                  title: Text(field.field),
                                  subtitle: Text(
                                    '${field.before} to ${field.after}',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
