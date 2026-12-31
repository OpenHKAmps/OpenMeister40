import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/tap_tempo.dart';

List<int?> _delays(List<int> timestamps) {
  final tempo = TapTempo();
  return [
    for (final time in timestamps) tempo.tap(Duration(milliseconds: time)),
  ];
}

void main() {
  test('average uses the latest four intervals and rounds only the result', () {
    expect(_delays([0, 400, 900, 1500, 2100, 2700]), [
      null,
      400,
      450,
      500,
      525,
      575,
    ]);
    expect(_delays([0, 400, 801]), [null, 400, 401]);
  });

  test('both directions include a deviation of exactly one quarter', () {
    expect(_delays([0, 300, 800]), [null, 300, 400]);
    expect(_delays([0, 500, 800]), [null, 500, 400]);
    // A change beyond that threshold uses the latest interval. The next
    // tap starts from this timestamp alone, without the old tempo.
    expect(_delays([0, 300, 801, 1201]), [null, 300, 501, 400]);
    expect(_delays([0, 500, 799, 1199]), [null, 500, 299, 400]);
  });

  test('clamp the result without distorting subsequent averages', () {
    for (final ms in [1, 50, 51, 52, 1359, 1360, 1361, 1999]) {
      expect(_delays([0, ms]), [null, ms.clamp(51, 1360)]);
    }
    expect(_delays([0, 1500, 2700]), [null, 1360, 1350]);
  });

  test('a pause of two seconds resets without issuing an edit', () {
    expect(_delays([0, 400, 2400, 3000, 5001, 5701]), [
      null,
      400,
      null,
      600,
      null,
      700,
    ]);
    final tempo = TapTempo();
    expect(tempo.tap(Duration.zero), isNull);
    expect(tempo.tap(const Duration(microseconds: 1999999)), 1360);
    expect(tempo.tap(const Duration(microseconds: 3999999)), isNull);
  });

  test('duplicate and backward timestamps restart the sequence safely', () {
    expect(_delays([0, 400, 400, 580, 100, 600]), [
      null,
      400,
      null,
      180,
      null,
      500,
    ]);
    final tempo = TapTempo()..tap(Duration.zero);
    tempo.reset();
    expect(tempo.tap(const Duration(milliseconds: 300)), isNull);
  });
}
