part of 'bank_comparison.dart';

const _directions = {
  ChangeDirection.all: 'All changes',
  ChangeDirection.increased: 'Increased',
  ChangeDirection.decreased: 'Decreased',
  ChangeDirection.other: 'Other',
};

const _groups = {
  ControlGroup.all: 'All controls',
  ControlGroup.amp: 'Amp',
  ControlGroup.eq: 'EQ',
  ControlGroup.effects: 'Effects',
  ControlGroup.powerSoak: 'Power Soak',
  ControlGroup.details: 'Details',
};

/// Presentation-only filters. Both menus apply to each individual difference.
class _ComparisonControls extends StatelessWidget {
  const _ComparisonControls({
    required this.direction,
    required this.group,
    required this.exact,
    required this.onDirection,
    required this.onGroup,
    required this.onExact,
    required this.onExpand,
  });

  final ChangeDirection direction;
  final ControlGroup group;
  final bool exact;
  final ValueChanged<ChangeDirection> onDirection;
  final ValueChanged<ControlGroup> onGroup;
  final ValueChanged<bool> onExact;
  final ValueChanged<bool>? onExpand;

  @override
  Widget build(BuildContext context) {
    final filters = [
      _FilterMenu(
        options: _directions,
        value: direction,
        onSelected: onDirection,
      ),
      _FilterMenu(options: _groups, value: group, onSelected: onGroup),
      MergeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: 0.8,
              child: Switch(
                value: exact,
                onChanged: onExact,
                activeTrackColor: const Color(0xff3979ba),
                activeThumbColor: _white,
                inactiveTrackColor: const Color(0xff394351),
                inactiveThumbColor: const Color(0xffc0c9d6),
                trackOutlineColor: const WidgetStatePropertyAll(
                  Colors.transparent,
                ),
              ),
            ),
            Flexible(
              child: InkWell(
                excludeFromSemantics: true,
                canRequestFocus: false,
                onTap: () => onExact(!exact),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    'Show exact values',
                    style: TextStyle(color: _white, fontSize: 14),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ];
    final actions = [
      for (final expand in [true, false])
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: _blue,
            disabledForegroundColor: _secondary,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          onPressed: onExpand == null ? null : () => onExpand!(expand),
          child: Text(expand ? 'Expand all' : 'Collapse all'),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Let both tool groups wrap according to the measured glyph widths.
      // Scaling the text should never squeeze the menu labels into the actions.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: filters,
          ),
          Wrap(children: actions),
        ],
      ),
    );
  }
}

class _FilterMenu<T extends Enum> extends StatelessWidget {
  const _FilterMenu({
    required this.options,
    required this.value,
    required this.onSelected,
  });

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final active = value != options.keys.first;
    return PopupMenuButton<T>(
      tooltip: '',
      position: PopupMenuPosition.under,
      color: _panel,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final option in options.entries)
          PopupMenuItem(
            value: option.key,
            child: Text(
              option.value,
              style: TextStyle(color: option.key == value ? _blue : _white),
            ),
          ),
      ],
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xff172c43) : _panel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? _blue : const Color(0xff334153)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                options[value]!,
                style: TextStyle(color: active ? _blue : _white, fontSize: 14),
              ),
            ),
            const SizedBox(width: 12),
            const Icon(Icons.keyboard_arrow_down, size: 20, color: _secondary),
          ],
        ),
      ),
    );
  }
}
