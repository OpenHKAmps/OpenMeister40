@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/storage/transfer_journal.dart';

void main() {
  test(
    'IndexedDB retains interrupted and completed transfers independently',
    () async {
      final route = 'Synthetic route ${DateTime.now().microsecondsSinceEpoch}';
      final before = List.generate(
        128,
        (slot) => GmPreset.fromBytes(List.filled(32, 0)..[1] = slot),
      );
      final plan = TransferPlan(
        before: GmSysex.reportBank(before),
        target: GmSysex.reportBank(before.toList()..[127] = before[0]),
      );
      for (final interrupt in [true, false]) {
        final bank = before.toList();
        late BankTransfer transfer;
        transfer = BankTransfer(
          plan,
          checkpoint: TransferJournal().start(route),
          isCurrent: () => true,
          send: (bytes) async {
            final frame = GmSysex.decode(bytes);
            switch (frame.command) {
              case 1:
                transfer.receive(GmSysex.reportBank(bank));
              case 0:
                transfer.receive(
                  GmSysex.reportPreset(frame.slot, bank[frame.slot]),
                );
              case 0x40:
                bank[frame.slot] = frame.preset;
                if (interrupt) {
                  transfer.cancel();
                } else {
                  transfer.receive(GmSysex.reportAck(true));
                }
              default:
                throw StateError('Unexpected test request');
            }
          },
        );
        final result = await transfer.run();
        expect(result.success, !interrupt, reason: result.error);
        final history = await TransferJournal().history(route);
        expect(history.length, interrupt ? 1 : 2);
        expect(history.first.complete, !interrupt);
        expect(history.first.verified, interrupt ? [] : [127]);
        expect(history.last.uncertainSlot, 127);
        expect(history.last.plan.before, plan.before);
        expect(history.last.plan.target, plan.target);
        expect(
          history.last.plan.compareRecovery(GmSysex.reportBank(bank)).applied,
          [127],
        );
      }
    },
  );
}
