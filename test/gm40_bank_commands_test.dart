@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

import 'support/fake_midi_driver.dart';

// A separate byte-level fixture keeps expectations independent of the
// production SysEx codec, bank projection, and plan's own message list.
Uint8List _frame(int endpoint, int command, [List<int> data = const []]) {
  final body = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0, endpoint, 0, command, ...data];
  final check = body.reduce((a, b) => a ^ b) & 127;
  return Uint8List.fromList([...body, check, 0xf7]);
}

typedef _Bank = List<List<int>>;

Uint8List _report(_Bank bank) =>
    _frame(10, 0x41, bank.expand((p) => p).toList());

_Bank _fixture({bool alternate = false}) => [
  for (var slot = 0; slot < 128; slot++)
    [
      // Include both ends of the eight-bit range and adjacent odd/even
      // values. The upper bits of byte 30 and bytes 26–29 are opaque.
      for (var field = 0; field < 13; field++) ...[
        (slot + field) & 1,
        (slot + field * 17 + (alternate ? 1 : 0)) & 127,
      ],
      for (var offset = 26; offset < 30; offset++)
        (slot + offset + (alternate ? 31 : 0)) & 127,
      (slot ^ (alternate ? 127 : 0)),
      ((slot % 5) << 4) | (slot & 15),
    ],
];

/// APP Store replaces only known parameters. Verify each routed address and
/// preserve reserved fields at that destination, even for an exact APP backup.
List<int> _store(List<int> source, List<int> destination) => [
  ...source.take(26),
  ...destination.getRange(26, 30),
  (destination[30] & 126) | (source[30] & 1),
  source[31],
];

enum _Failure { reject, interruptAfterWrite }

class _Peer {
  final bank = _fixture();
  final driver = FakeMidiDriver();
  final List<int> attempts = [];
  int? stopAt;
  _Failure? failure;
  late final Workstation studio;

  Future<void> connect() async {
    final root = await Directory.systemTemp.createTemp('gm40-commands-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = Catalog(root: root);
    await catalog.open();
    addTearDown(catalog.dispose);
    final midi = MidiTransport.rehearsal(
      driver: driver,
      openWireless: (_, _) => throw UnsupportedError('offline'),
      scanWireless: (_) => throw UnsupportedError('offline'),
    );
    studio = Workstation(catalog, midi, root: root);
    addTearDown(() async {
      studio.dispose();
      await driver.sources.close();
      await driver.setup.close();
    });
    driver.onWrite = _reply;
    await midi.refresh();
    await midi.connect('A', 'A');
    await Future<void>.delayed(Duration.zero);
    expect(studio.amp.panelCurrent, isTrue);
    expect(driver.writes.single.bytes, _frame(9, 0, [127, 127, 0]));
    driver.writes.clear();
  }

  void _reply(List<int> message) {
    void emit(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));
    switch (message[9]) {
      case 1:
        emit(_report(bank));
      case 0:
        final slot = message[12];
        emit(_frame(10, 0x40, [...message.getRange(10, 13), ...bank[slot]]));
      case 0x40:
        final slot = message[12];
        attempts.add(slot);
        if (slot == stopAt && failure == _Failure.reject) {
          emit(_frame(10, 0x4f, [0]));
          return;
        }
        bank[slot] = message.sublist(13, 45);
        if (slot == stopAt && failure == _Failure.interruptAfterWrite) {
          // The device changed its bank but the host never saw an ACK.
          studio.cancelTransfer();
          return;
        }
        emit(_frame(10, 0x4f, [127]));
      default:
        throw StateError('Unexpected command');
    }
  }

  /// Two protective reads, a final baseline check, then a preflight and
  /// verified readback around each Store. No extra message may slip through.
  void checkExchange(_Bank target, Iterable<int> slots, {int? failed}) {
    final expected = [
      for (var i = 0; i < 3; i++) _frame(9, 1),
      for (final slot in slots) ...[
        _frame(9, 0, [0, 0, slot]),
        _frame(9, 0x40, [0, 0, slot, ...target[slot]]),
        if (slot != failed) _frame(9, 0, [0, 0, slot]),
      ],
      if (failed == null) _frame(9, 1),
    ];
    expect(driver.writes.length, expected.length);
    for (final (i, actual) in driver.writes.indexed) {
      expect(actual.id, 'A');
      expect(actual.bytes, expected[i], reason: 'command $i');
    }
    driver.writes.clear();
  }
}

void main() {
  final addresses = List.generate(128, (i) => i);
  final original = _fixture();
  final source = _fixture(alternate: true);
  // Half these slots differ only in opaque bytes. A controller-only
  // comparison would skip them and fail the exact restoration check.
  final rawTarget = [
    for (final i in addresses)
      if (i.isOdd)
        [
          ...original[i].take(26),
          ...source[i].getRange(26, 30),
          source[i][30] ^ 1,
          original[i][31],
        ]
      else
        source[i],
  ];

  test('Store projects bypassed Delay only into the reviewed slot and preserves the raw backup', () async {
    final peer = _Peer();
    await peer.connect();
    final studio = peer.studio;
    await studio.catalog.add(fromDump(_report(source), 'APP source'));
    studio.openLibrary();
    studio.recall(17);
    studio.edit(53, 0);
    studio.arm();
    final review = await studio.reviewBank(destination: 7);
    final expected = original.toList();
    expected[7] = _store(source[17], original[7])
      ..[16] = 0
      ..[17] = 0;
    expect(review.plan.before, _report(original));
    expect(review.plan.target, _report(expected));
    expect(review.plan.slots, [7]);
    await review.commit((_) {});
    peer.checkExchange(expected, [7]);
    expect(studio.catalog.current.dump, _report(source));
    final restore = await studio.reviewBank();
    expect(restore.plan.target, _report(source));
  });

  test('each Store writes only the reviewed destination and retains its opaque fields', () async {
    final peer = _Peer();
    await peer.connect();
    final studio = peer.studio;
    await studio.catalog.add(fromDump(_report(source), 'APP source'));
    studio.openLibrary();
    final expected = original.toList();
    for (final destination in addresses) {
      // Use a different source index to expose source/destination confusion.
      final index = (destination + 17) % 128;
      studio.recall(index);
      studio.arm();
      final review = await studio.reviewBank(destination: destination);
      expect(review.plan.before, _report(expected));
      expect(review.plan.slots, [destination]);
      expected[destination] = _store(source[index], original[destination]);
      expect(review.plan.target, _report(expected));
      await review.commit((_) {});
      peer.checkExchange(expected, [destination]);
      expect(studio.storing, isFalse);
      expect(studio.amp.bankDump, _report(expected));
    }
    expect(peer.attempts, addresses);
    expect(_report(peer.bank), _report(expected));
    expect(studio.catalog.current.dump, _report(source));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('full raw restore and return to protected original verify all 128 addresses', () async {
    final peer = _Peer();
    await peer.connect();
    final studio = peer.studio;
    await studio.catalog.add(fromDump(_report(rawTarget), 'Restore'));
    for (final target in [rawTarget, original]) {
      final before = identical(target, rawTarget) ? original : rawTarget;
      final review = await studio.reviewBank();
      expect(review.plan.before, _report(before));
      expect(studio.catalog.items.last.dump, _report(before));
      expect(review.plan.target, _report(target));
      expect(review.plan.slots, addresses);
      await review.commit((_) {});
      peer.checkExchange(target, addresses);
      expect(_report(peer.bank), _report(target));
      expect(studio.amp.bankDump, _report(target));
      final history = (await studio.history()).first;
      expect(history.complete, isTrue);
      expect(history.verified, addresses);
      expect(history.plan.before, _report(before));
      expect(history.plan.target, _report(target));
      await studio.catalog.select(studio.catalog.items.length - 1);
    }
    expect(peer.attempts, [...addresses, ...addresses]);
  });

  for (final slot in [0, 64, 127]) {
    for (final failure in _Failure.values) {
      test(
        '${failure.name} at slot ${slot + 1} reconciles actual bytes without retry',
        () async {
          final peer = _Peer()
            ..stopAt = slot
            ..failure = failure;
          await peer.connect();
          final studio = peer.studio;
          await studio.catalog.add(fromDump(_report(rawTarget), 'Recovery'));
          final review = await studio.reviewBank();
          final progress = <TransferProgress>[];
          await expectLater(
            review.commit(progress.add),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'reason',
                contains(failure == _Failure.reject ? 'rejected' : 'cancelled'),
              ),
            ),
          );
          expect(progress.last.phase, TransferPhase.stopped);
          expect(progress.last.uncertainSlot, slot);
          expect(progress.last.verified, addresses.take(slot));
          expect(studio.amp.bankDump, isNull);
          peer.checkExchange(rawTarget, addresses.take(slot + 1), failed: slot);
          final count = slot + (failure == _Failure.reject ? 0 : 1);
          expect(
            _report(peer.bank),
            _report([...rawTarget.take(count), ...original.skip(count)]),
          );

          // Reopen durable history, then use a fresh bank read to disambiguate
          // the uncertain address. The journal alone cannot prove mutation.
          final saved = (await studio.history()).single;
          expect(saved.damaged, isFalse);
          expect(saved.complete, isFalse);
          expect(saved.plan.before, _report(original));
          expect(saved.plan.target, _report(rawTarget));
          expect(saved.uncertainSlot, slot);
          expect(saved.verified, addresses.take(slot));
          final recovery = await studio.inspectTransfer(saved);
          expect(recovery.applied, addresses.take(count));
          expect(recovery.unchanged, addresses.skip(count));
          expect(recovery.conflicts, isEmpty);
          await expectLater(review.commit((_) {}), throwsStateError);
          expect(peer.driver.writes.single.bytes, _frame(9, 1));
          expect(peer.attempts, addresses.take(slot + 1));
        },
      );
    }
  }
}
