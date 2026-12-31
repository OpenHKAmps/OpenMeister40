@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/storage/storage.dart';
import 'package:openmeister40/storage/transfer_journal.dart';

void main() {
  late Directory root;
  late LocalStore store;
  late TransferJournal journal;
  late List<GmPreset> bank;
  late TransferPlan plan;
  const route = 'USB / studio: 1 → MIDI';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('openmeister40-journal-');
    addTearDown(() => root.delete(recursive: true));
    journal = TransferJournal(root: root);
    store = LocalStore('transfers', root: root);
    bank = List.generate(
      128,
      (slot) => GmPreset.fromBytes(List.filled(32, 0)..[1] = slot),
    );
    final target = bank.toList()
      ..[1] = bank[99]
      ..[20] = bank[97];
    plan = TransferPlan(
      before: GmSysex.reportBank(bank),
      target: GmSysex.reportBank(target),
    );
  });

  Future<TransferResult> exercise({
    int? cancelAt,
    Future<void> Function(GmFrame)? afterSend,
    Future<void> Function(BankTransfer)? beforeFinalSave,
  }) {
    late BankTransfer transfer;
    final save = journal.start(route);
    transfer = BankTransfer(
      plan,
      checkpoint: (progress) async {
        if (progress.phase == TransferPhase.complete) {
          await beforeFinalSave?.call(transfer);
        }
        await save(progress);
      },
      isCurrent: () => true,
      send: (message) async {
        final frame = GmSysex.decode(message);
        switch (frame.command) {
          case 0x01:
            transfer.receive(GmSysex.reportBank(bank));
          case 0:
            transfer.receive(
              GmSysex.reportPreset(frame.slot, bank[frame.slot]),
            );
          case 0x40:
            bank[frame.slot] = frame.preset;
            if (frame.slot == cancelAt) {
              transfer.cancel();
            } else {
              transfer.receive(GmSysex.reportAck(true));
            }
          default:
            throw StateError('Unexpected message');
        }
        await afterSend?.call(frame);
      },
    );
    return transfer.run();
  }

  test(
    'restart after interruption distinguishes uncertain and read-back slots',
    () async {
      final result = await exercise(cancelAt: 20);
      expect(result.success, isFalse);
      final reopened = TransferJournal(root: root);
      final item = (await reopened.history(route)).single;
      expect(item.complete, isFalse);
      expect(item.damaged, isFalse);
      expect(item.uncertainSlot, 20);
      expect(item.verified, [1]);
      expect(item.plan.before, plan.before);
      expect(item.plan.target, plan.target);
      expect(item.plan.compareRecovery(GmSysex.reportBank(bank)).applied, [
        1,
        20,
      ]);
      expect(await reopened.history('other route'), isEmpty);
    },
  );

  test('successful attempts retain separate immutable snapshots', () async {
    final original = bank.toList();
    expect((await exercise()).success, isTrue);
    final initial = await store.readAll();
    bank = original;
    expect((await exercise()).success, isTrue);
    final rows = await store.readAll();
    expect(rows.length, 4);
    for (final entry in initial.entries) {
      expect(rows[entry.key], entry.value);
    }
    final records = await journal.history(route);
    expect(records, hasLength(2));
    expect(records.first.started.isBefore(records.last.started), isFalse);
    expect(records.first.complete, isTrue);
    expect(records.first.description, contains('2/2'));
    expect(records.first.verified, [1, 20]);
    expect(journal.warnings, isEmpty);
  });

  test(
    'concurrent edit stops next write, damaged state preserves both banks',
    () async {
      final result = await exercise(
        afterSend: (frame) async {
          if (frame.command == 0 && frame.slot == 1) {
            final state = (await store.readAll()).keys.singleWhere(
              (key) => key.endsWith('.state'),
            );
            await store.put(state, 'corrupt checkpoint');
          }
        },
      );
      expect(result.success, isFalse);
      expect(result.error, contains('journal changed'));
      expect(GmSysex.reportBank(bank), plan.before);
      final item = (await journal.history(route)).single;
      expect(item.complete, isFalse);
      expect(item.damaged, isTrue);
      expect(item.plan.before, plan.before);
      expect(item.plan.target, plan.target);
      expect(journal.warnings, hasLength(1));
    },
  );

  test('damaged plan is retained but cannot authorize recovery', () async {
    await exercise();
    final key = (await store.readAll()).keys.singleWhere(
      (key) => key.endsWith('.plan'),
    );
    await store.put(key, 'corrupt backup');
    expect(await journal.history(route), isEmpty);
    expect(journal.warnings.single, contains('Unreadable'));
    expect((await store.readAll())[key], 'corrupt backup');
  });

  test(
    'unreadable UTF-8 keeps recovery snapshots and intact attempts visible',
    () async {
      final original = bank.toList();
      await exercise(cancelAt: 20);
      final state = (await store.readAll()).keys.singleWhere(
        (key) => key.endsWith('.state'),
      );
      final file = File('${root.path}/transfers/$state');
      await file.writeAsBytes([0xff]);
      bank = original;
      await exercise();
      final attempts = await journal.history(route);
      final damaged = attempts.singleWhere((record) => record.damaged);
      expect(damaged.complete, isFalse);
      expect(damaged.plan.before, plan.before);
      expect(damaged.plan.target, plan.target);
      expect(damaged.verified, isEmpty);
      expect(
        attempts.singleWhere((record) => !record.damaged).complete,
        isTrue,
      );
      expect(journal.warnings.single, contains('Compare all slots'));
      expect(await file.readAsBytes(), [0xff]);
    },
  );

  test(
    'cancelling during final persistence cannot undo a verified transfer',
    () async {
      final started = Completer<BankTransfer>();
      final release = Completer<void>();
      final pending = exercise(
        beforeFinalSave: (transfer) {
          started.complete(transfer);
          return release.future;
        },
      );
      (await started.future).cancel();
      release.complete();
      final result = await pending;
      expect(result.success, isTrue);
      expect(result.journalError, isNull);
      expect(result.readback, plan.target);
      final record = (await journal.history(route)).single;
      expect(record.complete, isTrue);
      expect(record.verified, result.verified);
    },
  );

  test('late checkpoint failure is distinct from the device outcome', () async {
    final result = await exercise(
      beforeFinalSave: (_) async {
        throw StateError('Disk full');
      },
    );
    expect(result.success, isTrue);
    expect(result.readback, plan.target);
    expect(result.journalError, contains('Disk full'));
    expect(result.error, isNull);
    final record = (await journal.history(route)).single;
    expect(record.complete, isFalse);
    expect(record.verified, plan.slots);
  });
}
