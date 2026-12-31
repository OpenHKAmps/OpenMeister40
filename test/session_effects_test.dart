import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';

void main() {
  late AmpSession amp;
  final outgoing = <List<int>>[];
  Future<void> record(List<int> bytes) async => outgoing.add(bytes);

  void panel(Map<int, int> levels, {bool edit = true}) {
    final tone = GmPreset.fromValues({...amp.rawValues, ...levels});
    amp.receive(GmSysex.reportPreset(4, tone, editBuffer: edit));
  }

  void config(int mute, {int status = 1}) {
    amp.receive(GmSysex.reportConfig([16, mute, 0, status]));
  }

  setUp(() {
    outgoing.clear();
    amp = AmpSession()..connect(record);
  });
  tearDown(() {
    amp.dispose();
    expect(outgoing, isEmpty, reason: 'Monitoring may never emit a switch');
  });

  test('level-only reverb sweep updates the LED through final readback', () {
    // Synthetic intermediates cover the observed report count and endpoints.
    // No individual fixture value here claims a measured sweep position.
    config(0);
    panel({29: 0});
    expect(amp.values[54], 0);
    amp.enableLive(record);
    for (var i = 1; i <= 19; i++) {
      final raw = i == 1 ? 1 : (42 * i / 19).round();
      amp.receive(GmSysex.reportParameter(29, raw));
      expect(amp.values[29], raw >> 1);
      expect(amp.rawValues[29], raw);
      expect(amp.values[54], 127);
      expect(amp.effectIndicatorSource(54), EffectIndicatorSource.level);
    }
    config(0, status: 3);
    panel({29: 42});
    expect(amp.values[54], 127);
    expect(amp.rawValues[29], 42);
    expect(amp.config!.modified, isTrue);
    amp.receive(GmSysex.reportParameter(29, 0));
    expect(amp.values[54], 0);
  });

  for (final (level, cc, mask) in [(1, 52, 2), (28, 53, 4), (29, 54, 8)]) {
    test(
      'Store uses the full bypass flags and explicit CC$cc, never compact hints',
      () {
        panel({level: 177});
        final original = amp.rawValues;
        amp.receive(GmSysex.reportConfig([0, 14]));
        expect(amp.values[cc], 0);
        expect(amp.storeValues, original);
        config(mask);
        expect(amp.storeValues, {...original, level: 0});
        amp.receive([0xb0, cc, 127]);
        expect(amp.storeValues, original);
        config(0);
        amp.receive([0xb0, cc, 0]);
        expect(amp.storeValues, {...original, level: 0});
        expect(amp.rawValues, original);
      },
    );

    test('CC$cc uses native level when no switch evidence exists', () {
      panel({level: 0});
      config(0);
      expect(amp.values[cc], 0);
      panel({level: 1});
      expect(amp.values[level], 0);
      expect(amp.values[cc], 127);
      config(mask);
      expect(amp.values[cc], 0);
      expect(
        amp.effectIndicatorSource(cc),
        EffectIndicatorSource.candidateMute,
      );
      amp.receive([0xb0, level, 88]);
      expect(amp.values[cc], 0);
      config(0);
      expect(amp.values[cc], 127);
      amp.receive([0xb0, level, 0]);
      expect(amp.values[cc], 0);
      amp.receive([0xb0, level, 60]);
      expect(amp.values[cc], 127);
    });

    test('explicit CC$cc survives a panel refresh but not a recall', () {
      amp.receive([0xb0, cc, 0]);
      panel({level: 77});
      amp.receive(GmSysex.reportParameter(level, 83));
      config(0);
      expect(amp.values[cc], 0);
      expect(amp.effectIndicatorSource(cc), EffectIndicatorSource.switchInput);
      amp.receive(GmSysex.reportParameter(cc, 127));
      panel({level: 0});
      config(mask);
      expect(amp.values[cc], 127);
      expect(amp.rawValues[level], 0);
      expect(amp.rawValues.containsKey(cc), isFalse);
      amp.receive([0xc0, 4]);
      panel({level: 0}, edit: false);
      expect(amp.values[cc], 0);
      expect(amp.effectIndicatorSource(cc), EffectIndicatorSource.level);
    });
  }

  test('a local bypass remains independent until replaced or disconnected', () {
    panel({29: 63});
    amp.edit(54, 0);
    amp.edit(29, 80);
    panel({29: 127});
    expect(amp.values[54], 0);
    expect(amp.effectIndicatorSource(54), EffectIndicatorSource.localSwitch);
    amp.receive([0xb0, 54, 127]);
    expect(amp.values[54], 127);
    amp.receive([0xb0, 54, 0]);
    config(8);
    amp.disconnect();
    amp.connect(record);
    panel({29: 1});
    expect(amp.values[54], 127);
    expect(amp.effectIndicatorSource(54), EffectIndicatorSource.level);
  });

  test('offline APP edits preserve the audition switch selection', () {
    amp.disconnect();
    amp.load({28: 0, 53: 0});
    amp.edit(28, 73);
    expect(amp.values[53], 0);
    amp.edit(53, 127);
    amp.edit(28, 0);
    expect(amp.values[53], 127);
  });
}
