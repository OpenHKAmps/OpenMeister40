import 'sysex.dart';

/// Scripted simulator outcomes. Timeout cannot tell whether a write took
/// effect. A positive ACK can still be stale or precede a bad readback.
enum RestoreFault { nak, timeout, staleAck, badReadback }

/// One simulator attempt, with a zero-based target and one-based attempt.
/// Elapsed time includes simulated wire time. No clock or I/O is involved.
typedef RestoreAttempt = ({
  int slot,
  int attempt,
  Duration elapsed,
  RestoreFault? fault,
});

/// The caller can swap in [after] only after the entire rehearsal succeeds.
/// [before] remains an immutable rollback snapshot. Real hardware is unlikely
/// to provide equivalent atomicity across slots.
final class RestoreResult {
  RestoreResult._(this.before, List<GmPreset> staged, List<RestoreAttempt> log)
    : attempts = List.unmodifiable(log),
      after = log.last.fault == null ? List.unmodifiable(staged) : before;

  final List<GmPreset> before;
  final List<GmPreset> after;
  final List<RestoreAttempt> attempts;

  RestoreFault? get failure => attempts.last.fault;
  Duration get elapsed => attempts.last.elapsed;
}

/// Offline only. No transport, sender, clock or externally provided callback.
/// Both constructors freeze the complete target before simulation starts.
final class RestorePlan {
  RestorePlan.bank(List<GmPreset> bank) : _targets = _snapshot(bank).asMap();

  RestorePlan.single(int slot, GmPreset preset)
    : _targets = {RangeError.checkValueInInterval(slot, 0, 127): preset};

  final Map<int, GmPreset> _targets;

  static const ackDeadline = Duration(seconds: 1);
  static const maxRetries = 3;

  static List<GmPreset> _snapshot(List<GmPreset> bank) {
    if (bank.length != 128) {
      throw ArgumentError('A complete 128-slot bank is required.');
    }
    return List.unmodifiable(bank);
  }

  // DIN MIDI 31,250 baud, 10 bits per byte. Excludes amp processing and
  // transport overhead. Treat elapsed times as lower bounds only.
  static Duration _wire(List<int> bytes) =>
      Duration(microseconds: bytes.length * 320);

  /// For fault injection, index [faults] by (slot, attempt). A NAK retries the
  /// same slot. Missing ACK or mismatched readback aborts without retrying.
  RestoreResult rehearse(
    List<GmPreset> current, {
    Map<(int, int), RestoreFault> faults = const {},
  }) {
    final before = _snapshot(current);
    final staged = before.toList();
    final log = <RestoreAttempt>[];
    var elapsed = Duration.zero;

    for (final entry in _targets.entries) {
      final slot = entry.key;
      final expected = entry.value;
      final encoded = GmSysex.writePreset(slot, expected);
      final write = GmSysex.decode(encoded);
      if (write.fromAmp || write.isEditBuffer || write.slot != slot) {
        throw StateError('Unexpected rehearsal destination.');
      }

      for (var attempt = 1; ; attempt++) {
        elapsed += _wire(encoded);
        final injected = faults[(slot, attempt)];
        RestoreFault? fault;
        if (injected == RestoreFault.timeout) {
          elapsed += ackDeadline;
          fault = RestoreFault.timeout;
        } else {
          final ack = GmSysex.reportAck(injected != RestoreFault.nak);
          elapsed += _wire(ack);
          if (!GmSysex.decode(ack).acknowledged) {
            fault = RestoreFault.nak;
          } else {
            staged[slot] = write.preset;
            final request = GmSysex.requestPreset(slot);
            final reply = _readback(request, staged, injected);
            elapsed += _wire(request) + _wire(reply);
            final observed = GmSysex.decode(reply);
            if (!observed.fromAmp ||
                observed.isEditBuffer ||
                observed.slot != slot) {
              fault = RestoreFault.staleAck;
            } else if (!_identicalRecord(observed.preset, expected)) {
              fault = RestoreFault.badReadback;
            }
          }
        }

        log.add((slot: slot, attempt: attempt, elapsed: elapsed, fault: fault));
        if (fault == null) break;
        if (fault == RestoreFault.nak && attempt <= maxRetries) continue;
        return RestoreResult._(before, staged, log);
      }
    }

    return RestoreResult._(before, staged, log);
  }

  // A stale ACK may be followed by a reply to an older query. For a bad
  // readback, corrupt one reserved byte before framing a valid reply.
  static List<int> _readback(
    List<int> request,
    List<GmPreset> staged,
    RestoreFault? injected,
  ) {
    final address = GmSysex.decode(request).slot;
    final source = injected == RestoreFault.staleAck
        ? (address + 1) % 128
        : address;
    final data = staged[source].bytes.toList();
    if (injected == RestoreFault.badReadback) data[26] ^= 1;
    return GmSysex.reportPreset(source, GmPreset.fromBytes(data));
  }

  static bool _identicalRecord(GmPreset a, GmPreset b) {
    for (var offset = 0; offset < 32; offset++) {
      if (a.bytes[offset] != b.bytes[offset]) return false;
    }
    return true;
  }
}
