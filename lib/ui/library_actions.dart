part of 'library_view.dart';

/// Keep the iPad navigation bar compact. The centre title expands the
/// additional desktop tools, and narrow layouts keep them in reach.
class _ManageBar extends StatelessWidget {
  const _ManageBar({
    required this.narrow,
    required this.expanded,
    required this.onToggleTools,
    required this.onDiscard,
    required this.onSave,
  });

  final bool narrow;
  final bool expanded;
  final VoidCallback onToggleTools;
  final VoidCallback onDiscard;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      'Manage',
      style: _white.copyWith(fontWeight: FontWeight.w600),
    );
    final link = _white.copyWith(color: _blue);
    return Container(
      height: _rowHeight,
      decoration: const BoxDecoration(
        color: Color(0xff060608),
        border: Border(
          bottom: BorderSide(color: Color(0xff181822), width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onDiscard,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: Text('Discard', style: link),
              ),
            ),
          ),
          if (narrow)
            title
          else
            Tooltip(
              message: expanded ? 'Hide library tools' : 'Show library tools',
              child: InkWell(
                onTap: onToggleTools,
                child: Row(
                  children: [
                    const SizedBox(width: 20, height: _rowHeight),
                    title,
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      color: _blue,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onSave,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: Text('Save', style: link),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Anchor to the tapped ellipsis. Keep the original six commands together
/// on large screens. Scrolling reveals Compare, Move to and Copy to.
/// The expanded tools view also shows all commands without scrolling.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.slot,
    required this.last,
    required this.onSelected,
    required this.expanded,
  });
  final int slot;
  final bool last;
  final bool expanded;
  final ValueChanged<_Action> onSelected;

  Future<void> _open(BuildContext context) async {
    final anchor = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final center = anchor.localToGlobal(
      anchor.size.center(Offset.zero),
      ancestor: overlay,
    );
    final size = overlay.size;
    final mobile = size.width < 620;
    final rows = expanded || mobile ? _Action.values.length : 6;
    final height = _rowHeight * rows;
    const gap = 12.0;
    final top = center.dy - anchor.size.height / 2 - gap;
    final bottom = center.dy + anchor.size.height / 2 + gap;
    final above = size.height - bottom < height + 8 && top >= height + 8;
    final hasRoom = above || size.height - bottom >= height + 8;
    final origin = Offset(center.dx + 15, above ? top - height : bottom);
    final action = await showMenu<_Action>(
      context: context,
      position: RelativeRect.fromRect(origin & Size.zero, Offset.zero & size),
      color: const Color(0xfff2f2f7),
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      constraints: BoxConstraints(
        minWidth: 300,
        maxWidth: 300,
        maxHeight: height,
      ),
      menuPadding: EdgeInsets.zero,
      shape: _ActionPopover(above: above, arrow: hasRoom && !mobile),
      items: [
        for (final action in _Action.values)
          PopupMenuItem(
            value: action,
            enabled: _enabled(action),
            height: _rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              action.label,
              style: _white.copyWith(
                color: _enabled(action)
                    ? const Color(0xff007aff)
                    : const Color(0xff85858c),
              ),
            ),
          ),
      ],
    );
    if (context.mounted && action != null) onSelected(action);
  }

  bool _enabled(_Action action) =>
      !last ||
      (action != _Action.above &&
          action != _Action.below &&
          action != _Action.duplicate);

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Preset ${slot + 1} actions',
      icon: const Icon(Icons.more_horiz, color: _blue),
      onPressed: () => _open(context),
    );
  }
}

/// Use the menu's own material for the pointer so the shadow and fill stay
/// continuous. In constrained space the route may shift, so omit the arrow.
class _ActionPopover extends RoundedRectangleBorder {
  const _ActionPopover({required this.above, required this.arrow})
    : super(borderRadius: const BorderRadius.all(Radius.circular(13)));
  final bool above;
  final bool arrow;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final outline = super.getOuterPath(rect, textDirection: textDirection);
    if (!arrow || rect.width < 60) return outline;
    final base = Offset(rect.right - 15, above ? rect.bottom : rect.top);
    final pointer = Path()
      ..addPolygon([
        base + Offset(-13, above ? -7 : 7),
        base + Offset(0, above ? 12 : -12),
        base + Offset(13, above ? -7 : 7),
      ], true);
    return Path.combine(PathOperation.union, outline, pointer);
  }
}
