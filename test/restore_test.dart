import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/restore.dart';
import 'package:openmeister40/protocol/sysex.dart';

List<GmPreset> bank(int marker) => List.generate(128, (slot) {
  final data = List.filled(32, 0);
  data[1] = slot;
  data[26] = marker;
  return GmPreset.fromBytes(data);
});

void main() {
  test('full restore freezes source and verifies every slot in order', () {
    final current = bank(10);
    final target = bank(20);
    final plan = RestorePlan.bank(target);
    final expected = GmSysex.reportBank(target);
    target.clear();
    final result = plan.rehearse(current);
    expect(result.failure, isNull);
    expect(result.attempts.map((it) => it.slot), List.generate(128, (i) => i));
    expect(GmSysex.reportBank(result.after), expected);
    expect(GmSysex.reportBank(result.before), GmSysex.reportBank(current));
    expect(() => result.after.clear(), throwsUnsupportedError);
    expect(() => result.before.clear(), throwsUnsupportedError);
    expect(result.elapsed.inMicroseconds, 128 * (47 + 13 + 15 + 47) * 320);
  });

  test('one slot retries only on NAK and preserves neighbors', () {
    final current = bank(10);
    final plan = RestorePlan.single(127, bank(11)[0]);
    final result = plan.rehearse(
      current,
      faults: {(127, 1): RestoreFault.nak, (127, 2): RestoreFault.nak},
    );
    expect(result.failure, isNull);
    expect(result.attempts.map((it) => it.attempt), [1, 2, 3]);
    expect(result.attempts.map((it) => it.slot), everyElement(127));
    expect(result.after.take(127), current.take(127));
    expect(result.after.last.bytes[26], 11);
    expect(current.last.bytes[26], 10);
  });

  for (final fault in RestoreFault.values) {
    test(
      'stop at failed slot on ${fault.name}, without exposing partial state',
      () {
        final current = bank(10);
        final plan = RestorePlan.bank(bank(11));
        final result = plan.rehearse(
          current,
          faults: {for (var i = 1; i <= 4; i++) (126, i): fault},
        );
        expect(result.failure, fault);
        expect(result.attempts.last.slot, 126);
        expect(result.attempts.last.attempt, fault == RestoreFault.nak ? 4 : 1);
        expect(result.after, same(result.before));
        expect(result.after, current);
        if (fault == RestoreFault.timeout) {
          expect(
            result.elapsed - result.attempts[125].elapsed,
            RestorePlan.ackDeadline + const Duration(microseconds: 47 * 320),
          );
        }
      },
    );
  }

  test('reject incomplete sources, destinations and invalid slots', () {
    expect(() => RestorePlan.bank([]), throwsArgumentError);
    expect(() => RestorePlan.single(128, bank(1).first), throwsRangeError);
    expect(() => RestorePlan.bank(bank(1)).rehearse([]), throwsArgumentError);
  });
}
