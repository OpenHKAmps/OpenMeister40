import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';

GmPreset _preset(int slot, int revision) => GmPreset.fromBytes(
  List.filled(32, 0)
    ..[1] = slot
    ..[3] = revision
    ..[26] = 91
    ..[30] = 64
    ..[31] = slot % 5 * 16,
);

List<GmPreset> _bank(int revision) =>
    List.generate(128, (slot) => _preset(slot, revision));

TransferPlan _plan({int? slot}) => TransferPlan(
  before: GmSysex.reportBank(_bank(0)),
  target: GmSysex.reportBank(_bank(1)),
  slot: slot,
);

/// In-memory endpoint. Tests can inject responses before the driver future
/// resolves, hold the handoff, deliver stale callbacks, or alter stored data.
class _Wire {
  _Wire(this.plan, {Duration timeout = const Duration(seconds: 2)}) {
    transfer = BankTransfer(
      plan,
      send: _send,
      isCurrent: () => active,
      onProgress: progress.add,
      checkpoint: (record) async {
        await persist?.call(record);
        journal.add(record);
      },
      timeout: timeout,
    );
  }

  final TransferPlan plan;
  late final BankTransfer transfer;
  bool active = true;
  final bank = _bank(0);
  final journal = <TransferProgress>[];
  final progress = <TransferProgress>[];
  final sent = <List<int>>[];
  Future<void> Function(TransferProgress)? persist;
  Future<void> Function(GmFrame, List<int>)? reply;

  Iterable<List<int>> get writes =>
      sent.where((data) => !GmSysex.isReadRequest(data));

  Future<void> _send(List<int> bytes) async {
    sent.add(List.of(bytes));
    transfer.receive(bytes); // MIDI Out/Thru echo
    final request = GmSysex.decode(bytes);
    final List<int> response;
    switch (request.command) {
      case 1:
        response = GmSysex.reportBank(bank);
      case 0:
        response = GmSysex.reportPreset(request.slot, bank[request.slot]);
      case 0x40:
        if (request.isEditBuffer || request.fromAmp) {
          throw StateError('Unexpected simulator target');
        }
        bank[request.slot] = request.preset;
        response = GmSysex.reportAck(true);
      default:
        throw StateError('Unexpected command');
    }
    if (reply case final custom?) {
      await custom(request, response);
    } else {
      transfer.receive(response);
    }
  }
}

void main() {
  test('plan validates both whole banks and freezes exact approved bytes', () {
    final before = GmSysex.reportBank(_bank(0));
    final desired = _bank(1);
    desired[127] = GmPreset.fromBytes(desired[127].bytes.toList()..[31] = 0);
    final target = GmSysex.reportBank(desired);
    final plan = TransferPlan(before: before, target: target, slot: 127);
    target[4000] ^= 4;
    before[2000] ^= 32;
    expect(plan.slots, [127]);
    expect(plan.changesPower, isTrue);
    expect(plan.before, GmSysex.reportBank(_bank(0)));
    expect(plan.target, GmSysex.reportBank(_bank(0)..[127] = desired[127]));
    expect(plan.messages.single, GmSysex.writePreset(127, desired[127]));
    expect(() => plan.messages.single[0] = 1, throwsUnsupportedError);
    expect(() => plan.target[4000] = 1, throwsUnsupportedError);
    expect(
      () => TransferPlan(before: plan.before, target: target),
      throwsFormatException,
    );
    expect(
      () => TransferPlan(before: before, target: plan.target),
      throwsFormatException,
    );
    expect(
      () => TransferPlan(before: plan.before, target: GmSysex.requestBank()),
      throwsFormatException,
    );
    expect(() => _plan(slot: 128), throwsRangeError);
  });

  test(
    'all 128 changed slots require ACK and exact readback before advancement',
    () async {
      final wire = _Wire(_plan());
      wire.reply = (request, response) async {
        if (request.command == 0x40) {
          expect(wire.journal.last.uncertainSlot, request.slot);
          expect(wire.journal.last.verified.length, request.slot);
        }
        scheduleMicrotask(() => wire.transfer.receive(response));
      };
      final result = await wire.transfer.run();
      expect(result.error, isNull);
      expect(result.success, isTrue);
      expect(result.readback, wire.plan.target);
      expect(result.verified, wire.plan.slots);
      expect(wire.writes, wire.plan.messages);
      expect(wire.sent.length, 128 * 3 + 2);
      expect(wire.journal.last.phase, TransferPhase.complete);
      expect(wire.journal.first.verified, isEmpty);
      expect(
        jsonEncode(wire.journal.first.toJson()),
        contains(wire.plan.beforeHash),
      );
      expect(wire.plan.changesPower, isFalse);
      await expectLater(wire.transfer.run(), throwsStateError);
    },
  );

  test(
    'single slot accepts a synchronous bare ACK and ignores unrelated traffic',
    () async {
      final wire = _Wire(_plan(slot: 43));
      wire.reply = (request, response) async {
        wire.transfer.receive([0xf8]);
        wire.transfer.receive(GmSysex.reportConfig([0, 0, 0, 0]));
        wire.transfer.receive(GmSysex.reportParameter(56, 17));
        wire.transfer.receive(
          request.command == 0x40
              ? [0xf0, 0, 32, 68, 0, 16, 0, 10, 0, 79, 127, 247]
              : response,
        );
      };
      final result = await wire.transfer.run();
      expect(result.success, isTrue);
      expect(result.verified, [43]);
      expect(wire.writes, wire.plan.messages);
      expect(wire.bank[44].bytes, _preset(44, 0).bytes);
    },
  );

  test('no-op sends only fresh read requests', () async {
    final bank = GmSysex.reportBank(_bank(0));
    final wire = _Wire(TransferPlan(before: bank, target: bank));
    expect((await wire.transfer.run()).success, isTrue);
    expect(wire.writes, isEmpty);
  });

  test('stale baseline or changed slot blocks writes', () async {
    for (final staleBaseline in [true, false]) {
      final wire = _Wire(_plan());
      if (staleBaseline) wire.bank[100] = _preset(100, 2);
      wire.reply = (request, response) async {
        wire.transfer.receive(response);
        if (request.command == 1) wire.bank[0] = _preset(0, 2);
      };
      expect((await wire.transfer.run()).success, isFalse);
      expect(wire.writes, isEmpty);
    }
  });

  test(
    'failed journal, cancellation and revoked approval stop before handoff',
    () async {
      for (final action in ['fail', 'cancel', 'stale']) {
        final wire = _Wire(_plan());
        wire.persist = (record) async {
          if (record.phase != TransferPhase.writing) return;
          switch (action) {
            case 'fail':
              throw StateError('No space');
            case 'cancel':
              wire.transfer.cancel();
            case 'stale':
              wire.active = false;
          }
        };
        final result = await wire.transfer.run();
        expect(result.success, isFalse);
        expect(result.uncertainSlot, isNull);
        expect(wire.writes, isEmpty);
      }
    },
  );

  for (final fault in [
    'nak',
    'duplicate',
    'store',
    'program',
    'disconnect',
    'invalid',
    'wrongSlot',
    'buffer',
    'mismatch',
    'driver',
  ]) {
    test(
      'no retry on $fault, retains verified prefix and uncertain slot',
      () async {
        final wire = _Wire(_plan());
        wire.reply = (request, response) async {
          if (wire.writes.length != 2) {
            wire.transfer.receive(response);
            return;
          }
          final writing = request.command == 0x40;
          if (writing) {
            switch (fault) {
              case 'nak':
                response = GmSysex.reportAck(false);
              case 'duplicate':
                wire.transfer.receive(response);
              case 'store':
                wire.transfer.receive(GmSysex.reportParameter(80, 127));
              case 'program':
                wire.transfer.receive([0xcf, 22]);
              case 'disconnect':
                wire.active = false;
              case 'invalid':
                response[11] ^= 1;
              case 'driver':
                throw StateError('Handoff failed');
            }
          } else {
            switch (fault) {
              case 'wrongSlot':
                response = GmSysex.reportPreset(2, wire.bank[1]);
              case 'buffer':
                response = GmSysex.reportPreset(
                  1,
                  wire.bank[1],
                  editBuffer: true,
                );
              case 'mismatch':
                final bytes = wire.bank[1].bytes.toList()..[26] ^= 1;
                response = GmSysex.reportPreset(1, GmPreset.fromBytes(bytes));
            }
          }
          wire.transfer.receive(response);
        };
        final result = await wire.transfer.run();
        expect(result.success, isFalse);
        expect(result.uncertainSlot, 1);
        expect(result.verified, [0]);
        expect(wire.writes.length, 2);
        expect(wire.progress.last.phase, TransferPhase.stopped);
        // A negative response does not prove that the amp stayed unchanged.
        wire.bank[4] = _preset(4, 3);
        final recovery = wire.plan.compareRecovery(
          GmSysex.reportBank(wire.bank),
        );
        expect(recovery.applied, [0, 1]);
        expect(recovery.conflicts, [4]);
        expect(recovery.unchanged, hasLength(125));
      },
    );
  }

  test(
    'cancel a blocked driver handoff immediately and ignore late events',
    () async {
      final wire = _Wire(_plan());
      final blocked = Completer<void>();
      final reached = Completer<void>();
      wire.reply = (request, response) async {
        if (request.command == 0x40) {
          reached.complete();
          await blocked.future;
        }
        wire.transfer.receive(response);
      };
      final pending = wire.transfer.run();
      await reached.future;
      wire.transfer.cancel();
      final result = await pending;
      expect(result.error, contains('cancelled'));
      expect(result.uncertainSlot, 0);
      blocked.complete();
      await Future<void>.delayed(Duration.zero);
      expect(wire.writes.length, 1);
    },
  );

  test('missing ACK times out, late ACK cannot resume a transfer', () async {
    final wire = _Wire(_plan(), timeout: const Duration(milliseconds: 80));
    wire.reply = (request, response) async {
      if (request.command != 0x40) wire.transfer.receive(response);
    };
    final result = await wire.transfer.run();
    expect(result.error, contains('timed out'));
    expect(result.uncertainSlot, 0);
    wire.transfer.receive(GmSysex.reportAck(true));
    expect(wire.writes.length, 1);
  });

  test(
    'final full-bank verification detects drift outside the target',
    () async {
      final wire = _Wire(_plan(slot: 3));
      wire.reply = (request, response) async {
        wire.transfer.receive(response);
        if (request.command == 0x40) wire.bank[100] = _preset(100, 2);
      };
      final result = await wire.transfer.run();
      expect(result.success, isFalse);
      expect(result.verified, [3]);
      expect(wire.plan.compareRecovery(result.readback!).conflicts, [100]);
    },
  );
}
