import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../amp/midi.dart';
import 'sysex.dart';

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<GmPreset> _bank(List<int> bytes) {
  final frame = GmSysex.decode(bytes);
  if (!frame.fromAmp || frame.command != 0x41) {
    throw const FormatException('A full GM40 bank report is required.');
  }
  return frame.bank;
}

/// Immutable, byte-exact plan for one destination or a full bank.
/// Both inputs are complete GM40 bank reports. A single-slot operation
/// takes only that index from the target. All other slots retain their
/// original bytes, even if the supplied target differs elsewhere.
final class TransferPlan {
  factory TransferPlan({
    required List<int> before,
    required List<int> target,
    int? slot,
  }) {
    if (slot != null) RangeError.checkValueInInterval(slot, 0, 127, 'slot');
    final original = _bank(before);
    final desired = _bank(target);
    final after = original.toList();
    final changed = <int>[];
    for (var i = 0; i < 128; i++) {
      if (slot != null && i != slot) continue;
      if (_same(original[i].bytes, desired[i].bytes)) continue;
      after[i] = desired[i];
      changed.add(i);
    }
    return TransferPlan._(
      original,
      List.unmodifiable(after),
      List.unmodifiable(changed),
    );
  }

  TransferPlan._(this._original, this._desired, this.slots);

  final List<GmPreset> _original;
  final List<GmPreset> _desired;
  final List<int> slots;

  late final Uint8List before = GmSysex.reportBank(_original)
      .asUnmodifiableView();
  late final Uint8List target = GmSysex.reportBank(_desired)
      .asUnmodifiableView();

  /// Exact non-read messages in delivery order for a scoped transport permit.
  late final List<List<int>> messages = List.unmodifiable([
    for (final slot in slots)
      GmSysex.writePreset(slot, _desired[slot]).asUnmodifiableView(),
  ]);

  List<List<int>> get writes => messages;

  /// Exact stored Power Soak positions for the review and the MIDI permit.
  /// The key is a zero-based slot. These values are unrelated to live CC30.
  late final Map<int, ({int before, int after})> powerChanges =
      Map.unmodifiable({
        for (final slot in slots)
          if (_original[slot].values[30] != _desired[slot].values[30])
            slot: (
              before: _original[slot].values[30]!,
              after: _desired[slot].values[30]!,
            ),
      });

  bool get changesPower => powerChanges.isNotEmpty;

  /// Re-encoding every known field on the destination must produce the
  /// proposed bytes. Differences left over belong to unknown hardware fields.
  late final bool changesOpaque = slots.any(
    (i) => !_same(
      GmPreset.fromValues(_desired[i].values, base: _original[i]).bytes,
      _desired[i].bytes,
    ),
  );
  late final String beforeHash = sha256.convert(before).toString();
  late final String targetHash = sha256.convert(target).toString();

  /// Classify a fresh bank after an interrupted operation. Reread first.
  /// The result never authorizes another write or schedules a rollback.
  RecoveryReport compareRecovery(List<int> fresh) {
    final observed = _bank(fresh);
    final applied = <int>[];
    final unchanged = <int>[];
    final conflicts = <int>[];
    for (var i = 0; i < 128; i++) {
      if (_same(observed[i].bytes, _original[i].bytes)) {
        if (slots.contains(i)) unchanged.add(i);
      } else if (_same(observed[i].bytes, _desired[i].bytes)) {
        applied.add(i);
      } else {
        conflicts.add(i);
      }
    }
    return RecoveryReport._(applied, unchanged, conflicts);
  }
}

/// A conflict includes a change in any slot outside the plan.
final class RecoveryReport {
  RecoveryReport._(List<int> applied, List<int> unchanged, List<int> conflicts)
    : applied = List.unmodifiable(applied),
      unchanged = List.unmodifiable(unchanged),
      conflicts = List.unmodifiable(conflicts);

  final List<int> applied;
  final List<int> unchanged;
  final List<int> conflicts;
}

enum TransferPhase {
  baseline,
  checking,
  writing,
  verifying,
  finalBank,
  complete,
  stopped,
}

/// Slots are zero-based. [verified] records individual readbacks, even if
/// another device later changes the bank before final verification.
final class TransferProgress {
  TransferProgress._(
    this.plan,
    this.phase,
    this.slot,
    this.uncertainSlot,
    List<int> verified,
    this.error,
  ) : verified = List.unmodifiable(verified);

  final TransferPlan plan;
  final TransferPhase phase;
  final int? slot;
  final int? uncertainSlot;
  final List<int> verified;
  final String? error;
  int get total => plan.slots.length;

  /// Persist with the original and target banks plus the route identity.
  /// Hashes associate the journal with the snapshots. They are not an
  /// amplifier identity or proof that the amplifier committed a write.
  Map<String, Object?> toJson() => {
    'version': 1,
    'beforeSha256': plan.beforeHash,
    'targetSha256': plan.targetHash,
    'slots': plan.slots,
    'phase': phase.name,
    'slot': slot,
    'uncertainSlot': uncertainSlot,
    'verified': verified,
    'error': error,
  };
}

final class TransferResult {
  TransferResult._(this.progress, this.readback, {this.journalError});

  final TransferProgress progress;

  /// Final bank if obtained, including a mismatched final bank.
  final Uint8List? readback;

  /// A final checkpoint could not be confirmed after exact readback.
  /// The verified device result still stands. Never repeat a write for this.
  final String? journalError;
  bool get success => progress.phase == TransferPhase.complete;
  String? get error => progress.error;
  int? get uncertainSlot => progress.uncertainSlot;
  List<int> get verified => progress.verified;
}

/// One-shot, transport-independent, sequential preset transfer.
///
/// The owner supplies an exclusive, explicitly approved route. Route only
/// that endpoint's complete frames to [receive], revoke on disconnect, and
/// keep the original and target dumps independently of this object's lifetime.
/// The sender must never replay a message on reconnection. No automatic
/// retries, rollback or resumption are safe after a lost ACK.
final class BankTransfer {
  BankTransfer(
    this.plan, {
    required this.send,
    required this.isCurrent,
    this.onProgress,
    this.checkpoint,
    this.timeout = const Duration(seconds: 8),
  }) {
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout');
    }
  }

  final TransferPlan plan;
  final Future<void> Function(List<int>) send;
  final bool Function() isCurrent;
  final void Function(TransferProgress progress)? onProgress;
  final Future<void> Function(TransferProgress progress)? checkpoint;
  final Duration timeout;

  final _verified = <int>[];
  bool _started = false;
  bool _finished = false;
  String? _reason;
  int? _slot;
  int? _uncertain;
  int? _expected;
  Completer<GmFrame>? _reply;
  void Function()? _interrupt;

  void cancel() => _stop('Transfer cancelled.');

  void _stop(String reason) {
    if (_finished || _reason != null) return;
    _reason = reason;
    _interrupt?.call();
  }

  void _check() {
    if (_reason != null) throw StateError(_reason!);
    if (!isCurrent()) throw StateError('Transfer route or approval changed.');
  }

  /// A program announcement or STORE edge invalidates a bank review even
  /// if later input restores the previous slot or disarms STORE. Only accept
  /// checked amp reports here. An echoed host parameter write is not input.
  static bool interruptsReview(List<int> bytes) =>
      _externalControl(bytes) != null;

  static String? _externalControl(List<int> bytes) {
    const program = 'Program change during transfer.';
    const store = 'Amplifier STORE changed during transfer.';
    if (bytes.length < 10) {
      return switch (AmpMessage.decode(bytes)) {
        ProgramChange() || ControlChange(cc: 16) => program,
        ControlChange(cc: 80) => store,
        _ => null,
      };
    }
    if (bytes.first != 0xf0 || bytes[7] != 10 || bytes[9] != 4) return null;
    try {
      return switch (GmSysex.decode(bytes).parameterId) {
        16 => program,
        80 => store,
        _ => null,
      };
    } on FormatException {
      // The active transfer's ordinary reply validation handles corruption.
      return null;
    }
  }

  /// Ignore host echoes, MIDI clock and unrelated traffic. Treat unexpected
  /// amp transfer replies as conflicts. A stale ACK arriving during another
  /// write has no sequence number. It cannot replace the exact slot readback.
  void receive(List<int> bytes) {
    if (!_started || _finished || _reason != null || bytes.isEmpty) return;
    final status = bytes.first;
    if (_externalControl(bytes) case final reason?) {
      _stop(reason);
      return;
    }
    if (bytes.length < 10 ||
        status != 0xf0 ||
        bytes[7] != 0x0a ||
        bytes[1] != 0 ||
        bytes[2] != 0x20 ||
        bytes[3] != 0x44) {
      return;
    }
    final GmFrame frame;
    try {
      frame = GmSysex.decode(bytes);
    } on FormatException {
      _stop('Invalid amplifier reply.');
      return;
    }
    if (frame.command == 0x50 || frame.command == 4) return;
    final pending = _reply;
    if (pending == null || pending.isCompleted || frame.command != _expected) {
      _stop('Unexpected or duplicate amplifier reply.');
      return;
    }
    if (frame.command == 0x40 && (frame.isEditBuffer || frame.slot != _slot)) {
      _stop('Unexpected amplifier slot or edit buffer.');
      return;
    }
    pending.complete(frame);
  }

  // Bound the operation itself, including driver handoff or journal I/O.
  // Cancellation cannot retract a handoff that already reached the driver.
  Future<T> _bounded<T>(Future<T> Function() operation) async {
    _check();
    final aborted = Completer<T>();
    _interrupt = () => aborted.completeError(StateError(_reason!));
    try {
      final value = await Future.any<T>([
        aborted.future,
        Future<T>.sync(operation),
      ]).timeout(timeout);
      _check();
      return value;
    } finally {
      _interrupt = null;
    }
  }

  Future<GmFrame> _exchange(List<int> bytes, int command) async {
    final reply = Completer<GmFrame>();
    try {
      return await _bounded(() async {
        // Subscribe before handoff, since loopback may answer synchronously.
        _expected = command;
        _reply = reply;
        if (command == 0x4f) _uncertain = _slot;
        await send(bytes);
        return reply.future;
      });
    } finally {
      _expected = null;
      _reply = null;
    }
  }

  TransferProgress _snapshot(TransferPhase phase) => TransferProgress._(
    plan,
    phase,
    _slot,
    // The durable pre-write record must conservatively include a slot that
    // could have been handed off before a crash, even before ACK arrival.
    phase == TransferPhase.writing ? _slot : _uncertain,
    _verified,
    _reason,
  );

  Future<void> _report(TransferPhase phase, {bool persist = false}) async {
    _check();
    final progress = _snapshot(phase);
    onProgress?.call(progress);
    if (persist && checkpoint != null) {
      await _bounded(() => checkpoint!(progress));
    }
    _check();
  }

  Future<void> _transferSlot(int index) async {
    final slot = plan.slots[index];
    _slot = slot;
    await _report(TransferPhase.checking);
    final prior = await _exchange(GmSysex.requestPreset(slot), 0x40);
    if (!_same(prior.preset.bytes, plan._original[slot].bytes)) {
      throw StateError('Slot ${slot + 1} changed before writing.');
    }
    await _report(TransferPhase.writing, persist: true);
    final ack = await _exchange(plan.messages[index], 0x4f);
    if (!ack.acknowledged) {
      throw StateError('Amplifier rejected slot ${slot + 1}.');
    }
    await _report(TransferPhase.verifying);
    final reply = await _exchange(GmSysex.requestPreset(slot), 0x40);
    if (!_same(reply.preset.bytes, plan._desired[slot].bytes)) {
      throw StateError('Slot ${slot + 1} readback mismatch.');
    }
    _verified.add(slot);
    _uncertain = null;
  }

  /// Always produces a recovery record on interruption. A second call is
  /// a programming error, even if the first attempt failed before writing.
  Future<TransferResult> run() async {
    if (_started) throw StateError('This transfer has already been started.');
    _started = true;
    Uint8List? readback;
    try {
      await _report(TransferPhase.baseline, persist: true);
      final current = await _exchange(GmSysex.requestBank(), 0x41);
      if (!_same(GmSysex.reportBank(current.bank), plan.before)) {
        throw StateError('Amplifier bank changed since the backup.');
      }
      for (var i = 0; i < plan.slots.length; i++) {
        await _transferSlot(i);
        await _report(TransferPhase.verifying, persist: true);
      }
      _slot = null;
      await _report(TransferPhase.finalBank);
      final end = await _exchange(GmSysex.requestBank(), 0x41);
      readback = GmSysex.reportBank(end.bank).asUnmodifiableView();
      if (!_same(readback, plan.target)) {
        throw StateError('Final amplifier bank differs from the target.');
      }
      // Exact final readback is the commit point. From here on there is
      // nothing left to cancel on the device. A late cancel cannot contradict
      // a complete checkpoint, even if persistence is still pending.
      _check();
      _finished = true;
      final complete = _snapshot(TransferPhase.complete);
      try {
        onProgress?.call(complete);
      } catch (_) {
        // A detached observer cannot prevent the final journal update.
      }
      try {
        await checkpoint?.call(complete).timeout(timeout);
      } catch (error) {
        return TransferResult._(
          complete,
          readback,
          journalError: error.toString(),
        );
      }
      return TransferResult._(complete, readback);
    } catch (error) {
      _reason ??= error is TimeoutException
          ? 'Transfer timed out. Read the amplifier again.'
          : error.toString();
      final stopped = _snapshot(TransferPhase.stopped);
      try {
        onProgress?.call(stopped);
      } catch (_) {
        // The caller still needs a result if its progress callback failed.
      }
      return TransferResult._(stopped, readback);
    } finally {
      _finished = true;
    }
  }
}
