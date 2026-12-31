import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../protocol/transfer.dart';
import 'storage.dart';

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

String _encode(Map<String, Object?> data) {
  final body = jsonEncode(data);
  return '${_hash(body)}\n$body';
}

Map<String, dynamic> _decode(String record) {
  if (record.length > 65536 || record.indexOf('\n') != 64) {
    throw const FormatException('Unexpected transfer record format');
  }
  final body = record.substring(65);
  if (_hash(body) != record.substring(0, 64)) {
    throw const FormatException('Transfer record checksum mismatch');
  }
  final row = jsonDecode(body) as Map<String, dynamic>;
  if (row['version'] != 1) {
    throw const FormatException('Unsupported transfer record version');
  }
  return row;
}

/// Immutable snapshots and the latest durable progress for a single attempt.
/// Reconcile against a fresh read before trusting any historical slot status.
final class TransferRecord {
  TransferRecord._(
    this.plan,
    this.started,
    this.verified,
    this.uncertainSlot,
    this.complete,
    this.damaged,
  );

  final TransferPlan plan;
  final DateTime started;
  final List<int> verified;
  final int? uncertainSlot;
  final bool complete;
  final bool damaged;

  String get description {
    final time = started.toLocal().toString().split('.').first;
    final status = damaged
        ? 'Check all slots'
        : complete
        ? 'Complete'
        : 'Interrupted';
    return '$time · $status · ${verified.length}/${plan.slots.length} verified';
  }
}

/// One append-only snapshot per attempt and a separate progress file.
/// Losing, changing or truncating a checkpoint cannot replace the backup.
/// Native and web stores share the same compare-and-swap contract.
final class TransferJournal {
  TransferJournal({Object? root})
    : _store = LocalStore('transfers', root: root);

  final LocalStore _store;
  final warnings = <String>[];

  /// Create one callback per run. A failed persist propagates to the engine,
  /// preventing the next write. Route labels are hashed for safe path names,
  /// not used for device authentication.
  Future<void> Function(TransferProgress) start(String routeLabel) {
    final route = _hash(routeLabel);
    final now = DateTime.now().toUtc();
    final random = Random.secure();
    final nonce = List.generate(12, (_) => random.nextInt(256));
    final id = '$route-${now.microsecondsSinceEpoch}-${base64UrlEncode(nonce)}';
    TransferPlan? active;
    String? last;
    var closed = false;

    return (progress) async {
      if (closed) throw StateError('Transfer journal is closed.');
      final plan = progress.plan;
      if (active == null) {
        if (progress.phase != TransferPhase.baseline) {
          throw StateError('Begin the transfer journal with a baseline.');
        }
        final snapshot = _encode({
          'version': 1,
          'id': id,
          'started': now.toIso8601String(),
          'before': base64Encode(plan.before),
          'target': base64Encode(plan.target),
          'beforeSha256': plan.beforeHash,
          'targetSha256': plan.targetHash,
        });
        if (!await _store.insert('$id.plan', snapshot)) {
          throw StateError('Transfer snapshot already exists.');
        }
        active = plan;
      } else if (!identical(active, plan) ||
          progress.phase == TransferPhase.baseline) {
        throw StateError('Use a new journal for each transfer attempt.');
      }

      final next = _encode({'id': id, ...progress.toJson()});
      final prior = last;
      final written = prior == null
          ? await _store.insert('$id.state', next)
          : await _store.replaceIfUnchanged('$id.state', prior, next);
      if (!written) {
        throw StateError('Transfer journal changed during transfer.');
      }
      last = next;
      closed =
          progress.phase == TransferPhase.complete ||
          progress.phase == TransferPhase.stopped;
    };
  }

  /// Newest first. A damaged state returns the intact snapshots and a warning,
  /// never a fabricated success. Unreadable plans are retained on disk.
  Future<List<TransferRecord>> history(String routeLabel) async {
    warnings.clear();
    final route = _hash(routeLabel);
    final rows = await _store.readAll(
      onUnreadable: (key) {
        // Missing state is reported below alongside its intact plan.
        if (key.startsWith('$route-') && key.endsWith('.plan')) {
          warnings.add('Unreadable transfer backup retained: $key');
        }
      },
    );
    final result = <TransferRecord>[];
    for (final key in rows.keys) {
      if (!key.startsWith('$route-') || !key.endsWith('.plan')) continue;
      final id = key.substring(0, key.length - 5);
      try {
        final snapshot = _decode(rows[key]!);
        final started = DateTime.parse(snapshot['started'] as String);
        final plan = TransferPlan(
          before: base64Decode(snapshot['before'] as String),
          target: base64Decode(snapshot['target'] as String),
        );
        _validate(id, plan, snapshot);
        try {
          final state = _decode(rows['$id.state'] ?? '');
          _validate(id, plan, state);
          result.add(_restoreProgress(started, plan, state));
        } catch (_) {
          warnings.add('Progress unavailable for $started. Compare all slots.');
          result.add(
            TransferRecord._(plan, started, const [], null, false, true),
          );
        }
      } catch (_) {
        warnings.add('Unreadable transfer backup retained: $key');
      }
    }
    result.sort((a, b) => b.started.compareTo(a.started));
    return List.unmodifiable(result);
  }

  static void _validate(
    String id,
    TransferPlan plan,
    Map<String, dynamic> row,
  ) {
    if (row['id'] != id ||
        row['beforeSha256'] != plan.beforeHash ||
        row['targetSha256'] != plan.targetHash) {
      throw const FormatException('Snapshot mismatch');
    }
  }

  static TransferRecord _restoreProgress(
    DateTime started,
    TransferPlan plan,
    Map<String, dynamic> state,
  ) {
    final phase = TransferPhase.values.byName(state['phase'] as String);
    final verified = List<int>.unmodifiable(state['verified'] as List);
    final uncertain = state['uncertainSlot'] as int?;
    final complete = phase == TransferPhase.complete;
    if (verified.length > plan.slots.length ||
        verified.indexed.any((entry) => plan.slots[entry.$1] != entry.$2) ||
        (uncertain != null &&
            uncertain != plan.slots.elementAtOrNull(verified.length)) ||
        (complete && verified.length != plan.slots.length)) {
      throw const FormatException('Inconsistent transfer state');
    }
    return TransferRecord._(
      plan,
      started,
      verified,
      uncertain,
      complete,
      false,
    );
  }
}
