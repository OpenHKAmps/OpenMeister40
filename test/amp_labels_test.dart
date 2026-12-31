import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/amp_labels.dart';
import 'package:openmeister40/library/codec.dart';

void main() {
  final tone = {...Gm40Preset.empty().toSysex(), 29: 38, 56: 42};
  final other = {...tone, 29: 39};
  final named = Gm40Preset.fromSysex(tone, name: 'Air', author: 'Ada');
  final active = Gm40Library(
    name: 'Songs',
    presets: List.filled(128, Gm40Preset.empty())..[0] = named,
  );

  test('a slot number or a CC match alone cannot assign APP metadata', () {
    final labels = AmpLabels(active: active, references: const []);
    expect(labels.forSlot(0, null), (name: 'AMP 1A', credit: ''));
    expect(labels.forSlot(0, other).name, 'AMP 1A');
    expect(labels.forSlot(93, tone).name, 'AMP 24B');
    expect(labels.forSlot(0, tone), (name: 'Air', credit: 'APP match • Ada'));
    expect(labels.forSlot(127, null).name, 'AMP 32D');
  });

  test('catalogue labels follow the full stored sound across slots', () {
    final labels = AmpLabels(active: active, references: [active]);
    expect(labels.forSlot(5, tone), (
      name: 'Air',
      credit: 'Reference match • Ada',
    ));
    expect(labels.forSlot(5, {...tone, 57: 1}).name, 'AMP 2B');
    final conflict = active.copyWith(
      presets: List.of(active.presets)..[1] = named.copyWith(name: 'Echo'),
    );
    final uncertain = AmpLabels(
      active: active,
      references: [active, conflict, active],
    );
    expect(uncertain.forSlot(5, tone).name, 'AMP 2B');
    expect(uncertain.forSlot(0, tone).credit, 'APP match • Ada');
  });

  test('the factory exception excludes only Volume on the first 90 rows', () {
    final reference = active.copyWith(
      presets: List.of(active.presets)
        ..[90] = Gm40Preset.fromSysex(other, name: 'Extra'),
    );
    final labels = AmpLabels(
      active: active,
      references: [reference],
      factoryReference: reference,
    );
    expect(labels.forSlot(8, {...tone, 57: 1}), (
      name: 'Air',
      credit: 'Factory • volume differs • Ada',
    ));
    expect(labels.forSlot(8, {...other, 57: 1}).name, 'AMP 3A');
    expect(labels.forSlot(8, {...tone, 30: 124}).name, 'AMP 3A');
    expect(labels.forSlot(8, {...tone, 24: 1}).name, 'AMP 3A');
    expect(labels.forSlot(8, {...tone, 12: 1}).name, 'AMP 3A');
  });
}
