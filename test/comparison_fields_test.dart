import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/comparison.dart';
import 'package:openmeister40/protocol/sysex.dart';

void main() {
  final base = GmPreset.fromBytes(List.filled(32, 0));
  Gm40Library bank(Map<int, int> raw, {String name = 'Solo'}) {
    final preset = Gm40Preset.fromSysex(
      {...base.values, ...raw},
      name: name,
      author: 'Guest musician',
    );
    return Gm40Library(
      name: 'Set',
      presets: [preset, ...List.filled(127, Gm40Preset.fromSysex(base.values))],
    );
  }

  SlotChange compare(
    Map<int, int> a,
    Map<int, int> b, {
    String name = 'Solo',
  }) => BankComparison.libraries(bank(a), bank(b, name: name)).changes.single;

  test('native precision controls direction and readable deltas', () {
    final row = compare({56: 120, 21: 255, 4: 0}, {56: 121, 21: 168, 4: 255});
    final gain = row.fields.singleWhere((f) => f.label == 'Gain');
    expect(gain.field, 'Gain');
    expect(gain.before, '47% (120/255)');
    expect(gain.after, '47% (121/255)');
    expect(gain.beforeDisplay, '47%');
    expect(gain.afterDisplay, '47%');
    expect(gain.beforeMeter, 120 / 255);
    expect(gain.afterMeter, 121 / 255);
    expect(gain.direction, ChangeDirection.increased);
    expect(gain.delta, '1 step higher (120/255 to 121/255)');
    final bass = row
        .filtered(ChangeDirection.decreased, ControlGroup.eq)!
        .fields
        .single;
    expect(bass.beforeMeter, 1);
    expect(bass.delta, '34 percentage points lower');
    final delay = row
        .filtered(ChangeDirection.increased, ControlGroup.effects)!
        .fields
        .single;
    expect(delay.before, '51 ms');
    expect(delay.beforeDisplay, '51 ms');
    expect(delay.afterDisplay, '1360 ms');
    expect(delay.delta, '1309 ms higher');
    expect(delay.beforeMeter, isNull);
    expect(delay.afterMeter, isNull);
  });

  test('filter retains credits and address but removes hidden controls from search', () {
    final row = compare({}, {21: 23, 56: 50}, name: 'Finale (127/255)');
    expect(row.filtered(ChangeDirection.all, ControlGroup.all), same(row));
    expect(row.filtered(ChangeDirection.other, ControlGroup.amp), isNull);
    final visible = row.filtered(ChangeDirection.increased, ControlGroup.amp)!;
    expect(visible.fields.single.label, 'Gain');
    expect(visible.matches('bass'), isFalse);
    expect(visible.title, row.title);
    for (final term in ['#1', '1A', 'Solo', 'Finale', 'guest musician']) {
      expect(visible.matches(term), isTrue, reason: term);
    }
    expect(() => visible.fields.clear(), throwsUnsupportedError);
    final name = row
        .filtered(ChangeDirection.other, ControlGroup.details)!
        .fields
        .single;
    expect(name.afterDisplay, 'Finale (127/255)');
    expect(name.delta, isNull);
    expect(name.isSwitch, isFalse);
    expect(name.afterMeter, isNull);
  });

  test('packed modulation type and rate are independent', () {
    final row = compare({12: 63}, {12: 124});
    final type = row
        .filtered(ChangeDirection.other, ControlGroup.effects)!
        .fields
        .single;
    expect(type.after, 'Flanger');
    expect(type.afterMeter, isNull);
    expect(type.isSwitch, isFalse);
    final rate = row
        .filtered(ChangeDirection.decreased, ControlGroup.effects)!
        .fields
        .single;
    expect(rate.afterDisplay, '60/63');
    expect(rate.beforeMeter, 1);
    expect(rate.afterMeter, 60 / 63);
    expect(rate.delta, '3 steps lower');
    expect(compare({12: 1}, {12: 65}).fields.single.label, 'Modulation type');
  });

  test('groups distinguish switches, channel and numeric controls', () {
    final row = compare({}, {
      for (final id in [1, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57]) id: 255,
      55: 127,
      63: 127,
      64: 127,
      31: 42,
    });
    expect(
      row.filtered(ChangeDirection.increased, ControlGroup.eq)!.fields,
      hasLength(5),
    );
    expect(
      row.filtered(ChangeDirection.increased, ControlGroup.amp)!.fields,
      hasLength(2),
    );
    expect(
      row.filtered(ChangeDirection.increased, ControlGroup.effects)!.fields,
      hasLength(4),
    );
    final other = row.filtered(ChangeDirection.other, ControlGroup.all)!;
    final switches = other.fields.where((f) => f.isSwitch);
    expect(
      switches.map((f) => f.label),
      unorderedEquals(['FX loop', 'Noise gate', 'Boost']),
    );
    for (final field in switches) {
      expect(
        field.group,
        field.label == 'FX loop' ? ControlGroup.effects : ControlGroup.amp,
      );
      expect(field.beforeDisplay, 'Off');
      expect(field.afterDisplay, 'On');
      expect(field.beforeMeter, isNull);
      expect(field.delta, isNull);
    }
    expect(other.fields.singleWhere((f) => !f.isSwitch).label, 'Channel');
  });

  test('only two nonzero power settings have a direction', () {
    final power = compare({30: 93}, {30: 124}).fields.single;
    expect(power.group, ControlGroup.powerSoak);
    expect(power.before, '20 W');
    expect(power.after, '40 W');
    expect(power.delta, '20 W higher');
    expect(power.direction, ChangeDirection.increased);
    expect(power.beforeMeter, isNull);
    for (final field in [
      compare({}, {30: 31}).fields.single,
      compare({30: 124}, {}).fields.single,
    ]) {
      expect(field.direction, ChangeDirection.other);
      expect(field.isSwitch, isFalse);
      expect(field.delta, isNull);
    }
  });

  test('reserved bits remain neutral details', () {
    final slots = List.filled(128, base);
    final before = GmSysex.reportBank(slots);
    slots.first = GmPreset.fromBytes(base.bytes.toList()..[30] = 64);
    final after = GmSysex.reportBank(slots);
    final report = BankComparison.frames(before, after, target: 'Set');
    final field = report.changes.single.fields.single;
    expect(field.group, ControlGroup.details);
    expect(field.direction, ChangeDirection.other);
    expect(field.afterDisplay, '64');
    expect(field.isSwitch, isFalse);
    expect(field.afterMeter, isNull);
  });
}
