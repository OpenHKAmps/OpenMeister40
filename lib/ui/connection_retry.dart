import '../midi/transport.dart';

/// The bar and settings show the same attempt from the transport's clock.
extension ConnectionRetryMessage on RetryProgress {
  String get retryStatus {
    if (exhausted) return 'Connection lost';
    final label = 'Retry $attempt/${RetryProgress.limit}';
    if (paused) return '$label paused';
    return running ? '$label…' : '$label in ${secondsRemaining}s';
  }

  String get retryDetail {
    if (paused && !exhausted) return 'Waiting for the amp to be idle';
    if (isPanel) {
      return exhausted ? 'Check MIDI IN and OUT, then retry.' : 'No amp reply';
    }
    return exhausted
        ? 'Check your MIDI connection, then retry.'
        : 'Waiting for MIDI interface';
  }
}
