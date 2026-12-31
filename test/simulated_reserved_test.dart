import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

void main() {
  test('simulated panel reports keep the selected record’s opaque bits', () {
    final amp = SimulatedAmp();
    final bank = GmSysex.decode(amp.exchange(GmSysex.requestBank())).bank
        .toList();
    // Distinct data at both ends catches reuse of a previously selected slot.
    for (final slot in [0, 127]) {
      final bytes = bank[slot].bytes.toList();
      bytes.setRange(26, 30, [slot, 127 - slot, 1, 126]);
      bytes[30] |= slot == 0 ? 0x2a : 0x54;
      bank[slot] = GmPreset.fromBytes(bytes);
    }
    amp.restore(bank);
    GmPreset panel() =>
        GmSysex.decode(amp.exchange(GmSysex.requestEditBuffer())).preset;
    for (final slot in [0, 127]) {
      amp.exchange([0xc0, slot]);
      expect(panel().bytes, bank[slot].bytes);
      amp.exchange([0xb0, 56, 48]);
      final edited = panel();
      expect(edited.bytes.skip(26), bank[slot].bytes.skip(26));
      expect(edited.values[56], isNot(bank[slot].values[56]));
      final destination = 127 - slot;
      amp.store(destination);
      final stored = GmSysex.decode(
        amp.exchange(GmSysex.requestPreset(destination)),
      ).preset;
      expect(
        stored.bytes.skip(26).take(5),
        bank[destination].bytes.skip(26).take(5),
      );
      expect(panel().bytes, stored.bytes);
      amp.restore(bank);
    }
  });
}
