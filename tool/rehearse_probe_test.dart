@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/protocol/settings.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'analyze_probe.dart' show verifiedProbeReplies;

// Compare privately. Matcher diagnostics for lists would disclose tone data.
void _same(List<int>? actual, List<int> expected, String label) {
  expect(listEquals(actual, expected), isTrue, reason: label);
}

GmPreset _rebuild(GmPreset preset, {bool edit = false}) {
  final cc = sysexToCc(preset.values);
  if (edit) cc[56] = (cc[56]! + 1) % 128;
  return GmPreset.fromValues(
    ccToSysex(cc, original: preset.values),
    base: preset,
  );
}

/// All operations are local. Model a slot write using the simulator’s
/// atomic bank replacement, then generate the ACK independently. A dropped
/// ACK after mutation cannot be distinguished from a failed write until read.
final class _Bench {
  _Bench(List<int> before) {
    _amp.restore(GmSysex.decode(before).bank);
  }

  final _amp = SimulatedAmp();
  final writes = <int>[];
  List<int> get dump => _amp.exchange(GmSysex.requestBank());

  Future<TransferResult> run(TransferPlan plan, {int? stopAfter}) {
    late final BankTransfer transfer;
    transfer = BankTransfer(
      plan,
      isCurrent: () => true,
      send: (bytes) async {
        if (GmSysex.isReadRequest(bytes)) {
          transfer.receive(_amp.exchange(bytes));
          return;
        }
        final frame = GmSysex.decode(bytes);
        if (frame.fromAmp || frame.command != 0x40 || frame.isEditBuffer) {
          throw StateError('Unexpected simulated message');
        }
        _amp.restore(
          GmSysex.decode(dump).bank.toList()..[frame.slot] = frame.preset,
        );
        writes.add(frame.slot);
        if (writes.length == stopAfter) {
          transfer.cancel();
        } else {
          transfer.receive(GmSysex.reportAck(true));
        }
      },
    );
    return transfer.run();
  }
}

void main() {
  final path = Platform.environment['OPENMEISTER_PROBE'] ?? '';
  if (path.isEmpty) {
    test(
      'offline probe rehearsal',
      () {},
      skip: 'Set OPENMEISTER_PROBE to opt in.',
    );
    return;
  }

  late Map<String, List<int>> replies;
  late List<int> baseline;
  late List<GmPreset> bank;
  late List<int> target;
  setUpAll(() {
    replies = verifiedProbeReplies(Directory(path));
    baseline = replies['bank1']!;
    bank = GmSysex.decode(baseline).bank;
    target = GmSysex.reportBank([
      for (final record in bank) _rebuild(record, edit: true),
    ]);
  });

  test('inspect opaque bits without printing controller or setup values', () {
    bool opaque(GmPreset preset) =>
        preset.bytes.getRange(26, 30).any((byte) => byte != 0) ||
        preset.bytes[30] & 0x7e != 0;
    final config = GmSysex.decode(replies['config']!).config;
    final panel = GmSysex.decode(replies['panel']!).preset;
    // Nonzero opaque bits are a finding, not a malformed record.
    debugPrint(
      'Opaque bits present in ${bank.where(opaque).length} stored records. '
      'Panel ${opaque(panel)}. Outside setup mask ${!GmSettings.canEdit(config)}.',
    );
  });

  test(
    'exact config, panel, paired bank and 128 stored record round trips',
    () {
      final config = replies['config']!;
      _same(
        GmSysex.reportConfig(GmSysex.decode(config).config.bytes),
        config,
        'config',
      );
      final panel = GmSysex.decode(replies['panel']!);
      _same(
        GmSysex.reportPreset(
          panel.slot,
          _rebuild(panel.preset),
          editBuffer: true,
        ),
        replies['panel']!,
        'panel',
      );
      _same(
        GmSysex.reportBank(bank.map((p) => _rebuild(p)).toList()),
        replies['bank2']!,
        'bank',
      );
      final amp = SimulatedAmp()..restore(bank);
      final changed = GmSysex.decode(target).bank;
      for (final (slot, preset) in bank.indexed) {
        final read = GmSysex.decode(amp.exchange(GmSysex.requestPreset(slot)));
        _same(read.preset.bytes, preset.bytes, 'stored record');
        final edited = changed[slot];
        expect(listEquals(edited.bytes, preset.bytes), isFalse);
        _same(
          edited.bytes.sublist(2),
          preset.bytes.sublist(2),
          'only gain may change',
        );
      }
    },
  );

  for (final count in [1, 5, 128]) {
    test('$count-slot restore then independent exact rollback', () async {
      final bench = _Bench(baseline);
      final slots = [for (var i = 0; i < count; i++) 127 - i * 128 ~/ count]
        ..sort();
      final edited = GmSysex.decode(target).bank;
      final selected = bank.toList();
      for (final slot in slots) {
        selected[slot] = edited[slot];
      }
      final desired = GmSysex.reportBank(selected);
      final plan = TransferPlan(
        before: baseline,
        target: count == 1 ? target : desired,
        slot: count == 1 ? slots.single : null,
      );
      expect(plan.changesPower, isFalse);
      expect(plan.slots, slots);
      final applied = await bench.run(plan);
      expect(applied.success, isTrue);
      expect(applied.verified, slots);
      _same(applied.readback, desired, 'final readback');
      final rollback = TransferPlan(before: bench.dump, target: baseline);
      final restored = await bench.run(rollback);
      expect(restored.success, isTrue);
      expect(bench.writes, [...slots, ...slots]);
      _same(restored.readback, baseline, 'rollback readback');
      _same(bench.dump, baseline, 'rollback');
    });
  }

  test(
    'interrupted handoff requires reread before explicit rollback',
    () async {
      final bench = _Bench(baseline);
      final plan = TransferPlan(before: baseline, target: target);
      final stopped = await bench.run(plan, stopAfter: 64);
      expect(stopped.success, isFalse);
      expect(stopped.uncertainSlot, 63);
      expect(stopped.verified, plan.slots.take(63));
      expect(bench.writes, plan.slots.take(64));
      final fresh = bench.dump;
      final recovery = plan.compareRecovery(fresh);
      expect(recovery.applied, plan.slots.take(64));
      expect(recovery.unchanged, plan.slots.skip(64));
      expect(recovery.conflicts, isEmpty);
      final rollback = TransferPlan(before: fresh, target: baseline);
      expect(rollback.slots, recovery.applied);
      expect((await bench.run(rollback)).success, isTrue);
      _same(bench.dump, baseline, 'interrupted rollback');
    },
  );
}
