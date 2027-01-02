import 'package:material_ui/material_ui.dart';

import '../library/comparison.dart';

part 'comparison_controls.dart';
part 'comparison_value.dart';

/// Read-only. No references to a session, route or mutable catalog.
class ComparisonPage extends StatefulWidget {
  const ComparisonPage({super.key, required this.comparison});
  final BankComparison comparison;
  @override
  State<ComparisonPage> createState() => _ComparisonPageState();
}

class _ComparisonPageState extends State<ComparisonPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  bool _details = false;
  bool _exact = false;
  ChangeDirection _direction = ChangeDirection.all;
  ControlGroup _group = ControlGroup.all;

  // The list creates tiles lazily. Track the slots here so that bulk actions
  // also apply to rows that haven't been rendered or have scrolled away.
  final _expanded = <int>{};
  bool _closedSingle = false;
  int _revision = 0;

  bool get _filtering =>
      _query.isNotEmpty ||
      _direction != ChangeDirection.all ||
      _group != ControlGroup.all;

  void _applyFilter(VoidCallback change) {
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    setState(() {
      change();
      _closedSingle = false;
      _revision++;
    });
  }

  void _setExpanded(int slot, bool open) {
    if (open) {
      _expanded.add(slot);
    } else {
      _expanded.remove(slot);
    }
  }

  void _expandAll(List<SlotChange> rows, bool open) {
    setState(() {
      for (final row in rows) {
        _setExpanded(row.slot, open);
      }
      _closedSingle = !open;
      _revision++;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.comparison;
    final rows = [
      for (final change in report.changes)
        if (change.filtered(_direction, _group) case final row?
            when row.matches(_query))
          row,
    ];
    final count = report.changes.length;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        backgroundColor: _panel,
        foregroundColor: _white,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        title: const Text(
          'Compare Memories',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1024),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < 580 * scale;
                final inset = narrow ? 12.0 : 24.0;
                final header = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Toolbar(
                      summary: !_filtering
                          ? '$count of 128 slots ${count == 1 ? "differs" : "differ"}'
                          : 'Showing ${rows.length} of $count ${count == 1 ? "slot" : "slots"}',
                      search: _search,
                      onFilter: (value) =>
                          _applyFilter(() => _query = value.trim()),
                      details: _details,
                      onDetails: () => setState(() => _details = !_details),
                      narrow: narrow,
                      canSearch: count > 0,
                    ),
                    if (count > 0)
                      _ComparisonControls(
                        direction: _direction,
                        group: _group,
                        exact: _exact,
                        onDirection: (value) =>
                            _applyFilter(() => _direction = value),
                        onGroup: (value) => _applyFilter(() => _group = value),
                        onExact: (value) => setState(() => _exact = value),
                        onExpand: rows.isEmpty
                            ? null
                            : (open) => _expandAll(rows, open),
                      ),
                    if (_details)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(
                          [
                            'Only differences are shown. Arrows compare the right value with the left. Hover or hold to see the amount. Both memories stay unchanged.',
                            if (report.includeCredits)
                              'Names and authors are included.'
                            else
                              'AMP data excludes names and authors.',
                            if (report.includeReserved)
                              'Reserved bits are included.'
                            else
                              'Comparing reserved bits requires two raw banks.',
                          ].join(' '),
                          style: const TextStyle(
                            color: _secondary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    _Headings(
                      before: report.before,
                      after: report.after,
                      narrow: narrow,
                    ),
                  ],
                );
                // Keep the search and column labels in view. With a keyboard or
                // unusually large type, let the header scroll to leave space.
                final pin =
                    constraints.maxHeight >= (narrow ? 640 : 460) * scale;
                final list = CustomScrollView(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (!pin) SliverToBoxAdapter(child: header),
                    if (rows.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            count == 0 ? 'No differences' : 'No matching slots',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: _secondary,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return _Slot(
                          key: ValueKey((_revision, row.slot)),
                          row: row,
                          narrow: narrow,
                          exact: _exact,
                          expanded:
                              _expanded.contains(row.slot) ||
                              (rows.length == 1 && !_closedSingle),
                          onChanged: (open) {
                            _setExpanded(row.slot, open);
                            if (rows.length == 1) _closedSingle = !open;
                          },
                        );
                      },
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                );
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  child: Column(
                    children: [
                      if (pin) header,
                      Expanded(child: list),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

const _canvas = Color(0xff090c11);
const _panel = Color(0xff11161e);
const _line = Color(0xff26313e);
const _white = Color(0xfff0f4fa);
const _secondary = Color(0xffa4b1c3);
const _blue = Color(0xff83c2ff);

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.summary,
    required this.search,
    required this.onFilter,
    required this.onDetails,
    required this.details,
    required this.narrow,
    required this.canSearch,
  });

  final String summary;
  final TextEditingController search;
  final ValueChanged<String> onFilter;
  final VoidCallback onDetails;
  final bool details;
  final bool narrow;
  final bool canSearch;

  @override
  Widget build(BuildContext context) {
    final count = Row(
      children: [
        Flexible(
          child: Text(
            summary,
            style: const TextStyle(
              color: _white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Comparison details',
          icon: Icon(
            details ? Icons.info : Icons.info_outline,
            size: 19,
            color: details ? _blue : _secondary,
          ),
          onPressed: onDetails,
        ),
      ],
    );
    final field = TextField(
      controller: search,
      style: const TextStyle(color: _white, fontSize: 14),
      cursorColor: _blue,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: _panel,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        hintText: 'Search slot, name or control',
        hintStyle: const TextStyle(color: _secondary),
        prefixIcon: const Icon(Icons.search, size: 21, color: _secondary),
        suffixIcon: search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear, color: _secondary, size: 18),
                onPressed: () {
                  search.clear();
                  onFilter('');
                },
              ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _blue),
        ),
      ),
      onChanged: onFilter,
    );
    return Padding(
      padding: EdgeInsets.only(
        top: narrow ? 4 : 12,
        bottom: canSearch ? 2 : 10,
      ),
      child: narrow
          ? Column(children: [count, if (canSearch) field])
          : Row(
              children: [
                Expanded(child: count),
                if (canSearch)
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 356),
                        child: field,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Both data rows and headings use the same grid. On a phone the control
/// label moves above the pair of values, preserving their left/right order.
class _Columns extends StatelessWidget {
  const _Columns({
    required this.narrow,
    required this.label,
    required this.left,
    required this.right,
    this.header = false,
  });
  final bool narrow;
  final bool header;
  final Widget label;
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        if (!narrow) Expanded(flex: 5, child: label),
        Expanded(flex: 6, child: left),
        SizedBox(
          width: narrow ? 20 : 46,
          child: header
              ? Icon(
                  Icons.arrow_forward,
                  size: narrow ? 15 : 19,
                  color: _secondary,
                )
              : null,
        ),
        Expanded(flex: 6, child: right),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 20,
        vertical: header ? 13 : 8,
      ),
      child: narrow && !header
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 3), row],
            )
          : row,
    );
  }
}

class _Headings extends StatelessWidget {
  const _Headings({
    required this.before,
    required this.after,
    required this.narrow,
  });
  final String before;
  final String after;
  final bool narrow;

  Widget _name(String value, Color color) => Tooltip(
    message: value,
    excludeFromSemantics: true,
    child: Text(
      value,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: Color(0xff1c2634),
      borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      border: Border(bottom: BorderSide(color: Color(0xff34455d))),
    ),
    child: _Columns(
      header: true,
      narrow: narrow,
      label: const Text(
        'Control',
        style: TextStyle(color: _secondary, fontWeight: FontWeight.w600),
      ),
      left: _name(before, _white),
      right: _name(after, _blue),
    ),
  );
}

class _Slot extends StatelessWidget {
  const _Slot({
    super.key,
    required this.row,
    required this.narrow,
    required this.expanded,
    required this.exact,
    required this.onChanged,
  });
  final SlotChange row;
  final bool narrow;
  final bool expanded;
  final bool exact;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final count = row.fields.length;
    final number = '#${row.slot + 1}';
    final title = row.title.trim().isEmpty
        ? 'Preset $number'
        : '$number  ${row.title}';
    final stackCount =
        narrow && MediaQuery.textScalerOf(context).scale(14) > 17;
    final summary = Text(
      '$count ${count == 1 ? "change" : "changes"}',
      style: const TextStyle(color: _secondary, fontSize: 13),
    );
    final name = Text(
      title,
      overflow: TextOverflow.ellipsis,
      maxLines: stackCount ? 2 : 1,
      style: const TextStyle(
        color: _white,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    );
    const divider = Border(bottom: BorderSide(color: _line));
    return ExpansionTile(
      initiallyExpanded: expanded,
      onExpansionChanged: onChanged,
      backgroundColor: const Color(0xff172335),
      collapsedBackgroundColor: _panel,
      collapsedIconColor: _secondary,
      iconColor: _blue,
      shape: divider,
      collapsedShape: divider,
      tilePadding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 20),
      title: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 44),
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
            decoration: BoxDecoration(
              color: const Color(0xff203959),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              row.address,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _blue,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(width: narrow ? 10 : 14),
          Expanded(
            child: stackCount
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, summary],
                  )
                : name,
          ),
          if (!stackCount) ...[const SizedBox(width: 6), summary],
        ],
      ),
      children: [
        // One selection region per slot avoids nested editable scroll positions
        // competing with the tile's expansion state in PageStorage.
        SelectionArea(
          child: Column(
            children: [
              for (final (index, field) in row.fields.indexed)
                ColoredBox(
                  color: index.isEven
                      ? const Color(0xff0e141d)
                      : const Color(0xff121a24),
                  child: _Columns(
                    narrow: narrow,
                    label: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        field.label,
                        style: const TextStyle(
                          color: Color(0xffc3cfdf),
                          fontSize: 14,
                        ),
                      ),
                    ),
                    left: _Value(field, right: false, exact: exact),
                    right: _Value(field, right: true, exact: exact),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
