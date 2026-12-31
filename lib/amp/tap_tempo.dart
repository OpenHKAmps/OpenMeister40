/// Convert monotonic timestamps to the editor's delay in milliseconds.
/// Four previous taps yield up to four intervals, including the new interval.
final class TapTempo {
  final _timestamps = <int>[];

  void reset() => _timestamps.clear();

  /// Whole-millisecond projection for editors with seven-bit controls.
  int? tap(Duration timestamp) => tapMilliseconds(timestamp)?.round();

  /// A first tap, a clock discontinuity or a two-second pause only starts
  /// the next series. Keep original timestamps even when the output clamps.
  /// Retain fractions so the native editor only quantizes the final code.
  double? tapMilliseconds(Duration timestamp) {
    final now = timestamp.inMicroseconds;
    double? delay;
    if (_timestamps.isNotEmpty) {
      final latest = now - _timestamps.last;
      if (latest <= 0 || latest >= 2 * Duration.microsecondsPerSecond) {
        reset();
      } else {
        final span = now - _timestamps.first;
        final count = _timestamps.length;
        // Compare with one quarter of the mean before rounding. An exact
        // 25% deviation still belongs to the current tempo.
        final changed = (latest * count - span).abs() * 4 > span;
        if (changed) reset();
        final micros = changed ? latest : span / count;
        delay = (micros / Duration.microsecondsPerMillisecond).clamp(
          51.0,
          1360.0,
        );
      }
    }
    if (_timestamps.length == 4) _timestamps.removeAt(0);
    _timestamps.add(now);
    return delay;
  }
}
