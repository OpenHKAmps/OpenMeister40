part of 'comparison.dart';

enum ChangeDirection { all, increased, decreased, other }

enum ControlGroup { all, amp, eq, effects, powerSoak, details }

ControlGroup _group(int cc) => switch (cc) {
  31 || 56 || 57 || 63 || 64 => ControlGroup.amp,
  >= 21 && <= 25 => ControlGroup.eq,
  30 => ControlGroup.powerSoak,
  _ => ControlGroup.effects,
};

ChangeDirection _direction(int from, int to) =>
    from < to ? ChangeDirection.increased : ChangeDirection.decreased;

String _difference(int from, int to, String unit, [String? plural]) {
  final count = (to - from).abs();
  final units = count == 1 ? unit : plural ?? unit;
  return '$count $units ${to > from ? "higher" : "lower"}';
}

/// One immutable difference. Display text, meter values and direction all
/// derive from the native fields. Metadata never acquires numeric semantics.
final class FieldChange {
  FieldChange._(
    this.label,
    this.before,
    this.after, {
    this.group = ControlGroup.details,
    this.direction = ChangeDirection.other,
    this.isSwitch = false,
    this.delta,
    this.beforeMeter,
    this.afterMeter,
    this.levels,
    String? beforeDisplay,
    String? afterDisplay,
  }) : beforeDisplay = beforeDisplay ?? before,
       afterDisplay = afterDisplay ?? after;

  final String label;
  String get field => label;
  final String before;
  final String after;
  final String beforeDisplay;
  final String afterDisplay;
  final ChangeDirection direction;
  final ControlGroup group;
  final bool isSwitch;
  final String? delta;
  final double? beforeMeter;
  final double? afterMeter;
  final ({int before, int after})? levels;
}

/// Compare wattages only when both selectors have a powered output.
/// Silent is a separate state.
const _watts = [0, 1, 5, 20, 40];

Iterable<FieldChange> _controlChanges(int cc, int x, int y) sync* {
  final parameter = byCc[cc]!;
  final group = _group(cc);
  if (cc == 12) {
    // The upper two bits choose a type. Only the lower six bits set rate.
    if (x >> 6 != y >> 6) {
      yield FieldChange._(
        parameter.label,
        parameter.choices[x >> 6],
        parameter.choices[y >> 6],
        group: group,
      );
    }
    final a = x & 63;
    final b = y & 63;
    if (a != b) {
      yield FieldChange._(
        'Modulation rate',
        '$a/63',
        '$b/63',
        group: group,
        direction: _direction(a, b),
        beforeMeter: a / 63,
        afterMeter: b / 63,
        delta: _difference(a, b, 'step', 'steps'),
      );
    }
  } else if (nativeLevelFields.contains(cc)) {
    final a = (x * 100 / 255).round();
    final b = (y * 100 / 255).round();
    yield FieldChange._(
      parameter.label,
      formatNativeLevel(x),
      formatNativeLevel(y),
      beforeDisplay: '$a%',
      afterDisplay: '$b%',
      group: group,
      direction: _direction(x, y),
      beforeMeter: x / 255,
      afterMeter: y / 255,
      levels: (before: x, after: y),
      delta: a == b
          ? '${_difference(x, y, "step", "steps")} ($x/255 to $y/255)'
          : _difference(a, b, 'percentage point', 'percentage points'),
    );
  } else if (cc == 4) {
    final a = delayMsForCode(x).round();
    final b = delayMsForCode(y).round();
    yield FieldChange._(
      parameter.label,
      '$a ms',
      '$b ms',
      beforeDisplay: '$a ms',
      afterDisplay: '$b ms',
      group: group,
      direction: _direction(x, y),
      delta: _difference(a, b, 'ms'),
    );
  } else {
    final power = cc == 30 && x != 0 && y != 0;
    yield FieldChange._(
      parameter.label,
      parameter.display(x),
      parameter.display(y),
      group: group,
      isSwitch: cc == 55 || cc == 63 || cc == 64,
      direction: power ? _direction(x, y) : ChangeDirection.other,
      delta: power ? _difference(_watts[x ~/ 31], _watts[y ~/ 31], 'W') : null,
    );
  }
}
