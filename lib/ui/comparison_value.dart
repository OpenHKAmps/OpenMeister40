part of 'bank_comparison.dart';

const _higher = Color(0xff41d89c);
const _lower = Color(0xffff747d);

/// A comparison cell never writes to the editor. The right column shows a
/// change relative to the left, including native steps hidden by rounding.
class _Value extends StatelessWidget {
  const _Value(this.field, {required this.right, required this.exact});

  final FieldChange field;
  final bool right;
  final bool exact;

  @override
  Widget build(BuildContext context) {
    final display = right ? field.afterDisplay : field.beforeDisplay;
    if (field.isSwitch) return _StateBadge(display);
    final text = exact ? (right ? field.after : field.before) : display;
    final delta = right ? field.delta : null;
    final color = switch (field.direction) {
      ChangeDirection.increased => _higher,
      ChangeDirection.decreased => _lower,
      _ => _blue,
    };
    final style = TextStyle(
      color: right && field.direction == ChangeDirection.other ? _blue : _white,
      fontSize: 15,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final value = text == display
        ? Text(text, style: style)
        : Text.rich(
            TextSpan(
              text: display,
              children: [
                TextSpan(
                  text: text.substring(display.length),
                  style: const TextStyle(
                    fontSize: 12,
                    color: _secondary,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
            style: style,
          );
    final fraction = right ? field.afterMeter : field.beforeMeter;
    if (delta == null && fraction == null) return value;

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context);
        final width = scale.scale(exact ? 168 : 98);
        final showMeter =
            fraction != null && constraints.maxWidth >= width + 84;
        final label = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: value),
            if (delta != null) ...[
              const SizedBox(width: 6),
              Icon(
                field.direction == ChangeDirection.increased
                    ? Icons.arrow_upward
                    : Icons.arrow_downward,
                color: color,
                size: 19,
                semanticLabel: delta,
              ),
            ],
          ],
        );
        if (!showMeter) return label;
        return Row(
          children: [
            SizedBox(
              width: width,
              child: Align(alignment: Alignment.centerLeft, child: label),
            ),
            SizedBox(
              width: 82,
              child: ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(3),
                  value: fraction,
                  color: right ? color : _white,
                  backgroundColor: const Color(0xff2a3748),
                ),
              ),
            ),
          ],
        );
      },
    );
    if (delta == null) return content;
    return Tooltip(message: delta, excludeFromSemantics: true, child: content);
  }
}

/// Distinct from a toggle. State is conveyed in words on both sides.
class _StateBadge extends StatelessWidget {
  const _StateBadge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final on = text == 'On';
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(minWidth: 58),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: on ? const Color(0xff1b395a) : const Color(0xff2c3642),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: on ? _blue : const Color(0xffc7d1df),
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
