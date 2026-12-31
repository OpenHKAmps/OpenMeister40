part of 'transport.dart';

/// One recovery attempt on the selected route. The original connection
/// request is separate and does not consume an automatic attempt.
@immutable
final class RetryProgress {
  const RetryProgress._(
    this.attempt,
    this.isPanel,
    this.secondsRemaining, {
    this.exhausted = false,
    this.paused = false,
  });

  static const limit = 3;
  static const _delay = 5;
  final int attempt;
  final int secondsRemaining;
  final bool exhausted;
  final bool paused;

  /// The interface is open but the amp has stopped answering.
  final bool isPanel;
  bool get running => secondsRemaining == 0 && !exhausted;
}

/// Only the connection indicators listen to the clock. A tick never triggers
/// discovery, changes route evidence or rebuilds the rest of the editor.
final class _RetrySchedule extends ValueNotifier<RetryProgress?> {
  _RetrySchedule() : super(null);

  Timer? _clock;
  int _used = 0;

  void reset() {
    _clock?.cancel();
    _clock = null;
    _used = 0;
    value = null;
  }

  /// Count dispatched attempts only. Repeated topology notifications must
  /// neither restart the countdown nor bypass a stopped connection.
  void schedule({
    required bool isPanel,
    required Future<void> Function() retry,
    bool Function()? ready,
  }) {
    final current = value;
    if (current != null && !current.running && current.isPanel == isPanel) {
      return;
    }
    _clock?.cancel();
    if (_used >= RetryProgress.limit) {
      value = RetryProgress._(_used, isPanel, 0, exhausted: true);
      return;
    }
    final attempt = _used + 1;
    var remaining = RetryProgress._delay;
    var lastTick = 0;
    _clock = Timer.periodic(const Duration(seconds: 1), (timer) {
      // A background browser tab can skip ticks. Run at most one check
      // when it resumes and never charge time spent blocked by Store.
      final elapsed = timer.tick - lastTick;
      lastTick = timer.tick;
      if (ready != null && !ready()) {
        if (value?.paused != true) {
          value = RetryProgress._(attempt, isPanel, remaining, paused: true);
        }
        return;
      }
      remaining = (remaining - elapsed).clamp(0, RetryProgress._delay);
      if (remaining == 0) {
        timer.cancel();
        _used = attempt;
      }
      value = RetryProgress._(attempt, isPanel, remaining);
      if (remaining == 0 && identical(timer, _clock)) unawaited(retry());
    });
    value = RetryProgress._(attempt, isPanel, remaining);
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }
}
