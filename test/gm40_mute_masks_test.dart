import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

// Synthetic frames. Only the individual long-format mask assignments
// and switch polarities reflect the isolated wired readbacks.
const _switches = [
  (cc: 9, bit: 1, set: 127),
  (cc: 52, bit: 2, set: 0),
  (cc: 53, bit: 4, set: 0),
  (cc: 54, bit: 8, set: 0),
];

List<bool> _mutes(List<int> payload) {
  final report = GmSysex.reportConfig(payload);
  expect(report.length, 12 + payload.length);
  final config = GmSysex.decode(report).config;
  expect(config.compact, payload.length == 2);
  return [
    config.globalMute,
    config.modulationMuted,
    config.delayMuted,
    config.reverbMuted,
  ];
}

void main() {
  test('identical mute bytes use layout-specific effect assignments', () {
    for (var mask = 0; mask < 16; mask++) {
      final extended = _mutes([0, mask, 0, 0]);
      final compact = _mutes([0, mask]);
      expect(extended, [
        for (final bit in [1, 2, 4, 8]) mask & bit != 0,
      ]);
      expect(compact, [
        for (final bit in [1, 8, 2, 4]) mask & bit != 0,
      ]);
    }
  });

  test('isolated switch reports change only the expected config bit', () {
    final amp = SimulatedAmp();
    final panel = amp.exchange(GmSysex.requestEditBuffer());
    final bank = amp.exchange(GmSysex.requestBank());
    void check(int expected) {
      final message = amp.exchange(GmSysex.requestConfig());
      expect(message.length, 16);
      expect(GmSysex.decode(message).payload, [0, expected, 0, 0]);
      expect(amp.exchange(GmSysex.requestEditBuffer()), panel);
      expect(amp.exchange(GmSysex.requestBank()), bank);
    }

    check(0);
    for (final item in _switches) {
      for (final value in [item.set, 127 - item.set]) {
        final reply = amp.exchange([0xb0, item.cc, value]);
        expect(reply, GmSysex.reportParameter(item.cc, value));
        check(value == item.set ? item.bit : 0);
      }
    }
    // Combined patterns exercise simulator independence only.
    for (final item in _switches) {
      amp.exchange([0xb0, item.cc, item.set]);
    }
    check(15);
    for (final item in _switches) {
      amp.exchange([0xb0, item.cc, 127 - item.set]);
      check(15 ^ item.bit);
      amp.exchange([0xb0, item.cc, item.set]);
    }
  });
}
