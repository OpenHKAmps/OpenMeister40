@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

import 'support/fake_midi_driver.dart';

typedef _Bytes = List<int>;

// All state and the firmware string are synthetic. The normal transport sees
// a wired duplex and must independently solicit the panel and model identity.
class _Duplex extends FakeMidiDriver {
  final bank = List.generate(
    128,
    (i) => GmPreset.fromBytes(
      List.filled(32, 0)
        ..[1] = i
        ..[26] = 127 - i
        ..[27] = i
        ..[28] = 73
        ..[29] = 61
        ..[30] = 126
        ..[31] = ((i % 5) << 4) | (i & 15),
    ),
  );
  final stores = <int>[];
  _Bytes? Function(GmFrame, _Bytes)? filter;

  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Fixture',
      wired: true,
      canReceive: true,
      canSend: true,
      connected: opened.contains('A'),
    ),
  ];

  void emit(_Bytes bytes) => sources.add((id: 'A', bytes: bytes));

  void respond(_Bytes bytes) {
    if (GmIdentity.isRequest(bytes)) {
      emit([
        0xf0,
        0x7e,
        3,
        6,
        2,
        0,
        32,
        68,
        16,
        0,
        9,
        0,
        ...'TEST'.codeUnits,
        0xf7,
      ]);
      return;
    }
    final request = GmSysex.decode(bytes);
    final _Bytes reply;
    switch (request.command) {
      case 0:
        reply = GmSysex.reportPreset(
          request.slot,
          bank[request.slot],
          editBuffer: request.isEditBuffer,
        );
      case 1:
        reply = GmSysex.reportBank(bank);
      case 0x10:
        reply = GmSysex.reportConfig([0, 0, 0, 0]);
      case 0x40:
        stores.add(request.slot);
        bank[request.slot] = request.preset;
        reply = GmSysex.reportAck(true);
      default:
        throw StateError('Unexpected fixture command');
    }
    final result = filter == null ? reply : filter!(request, reply);
    if (result != null) emit(result);
  }
}

GmPreset _change(GmPreset record, [int offset = 15, int mask = 1]) =>
    GmPreset.fromBytes(record.bytes.toList()..[offset] ^= mask);

// Change only the stored Power Soak selector. Leave the channel, switches
// and all unknown bytes untouched, independently of the app's encoder.
GmPreset _soak(GmPreset record, int ordinal) => GmPreset.fromBytes(
  record.bytes.toList()..[31] = (record.bytes[31] & 15) | (ordinal << 4),
);

void main() {
  late Directory root;
  late _Duplex peer;
  late MidiTransport route;
  late Catalog catalog;
  late Workstation studio;
  late List<GmPreset> original;

  _Bytes write(int slot) => GmSysex.writePreset(slot, _change(original[slot]));
  Future<void> pair() async {
    await route.send(GmSysex.requestBank());
    await route.send(GmSysex.requestBank());
  }

  setUp(() async {
    final platform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = platform);
    root = await Directory.systemTemp.createTemp('wired-store-');
    addTearDown(() => root.delete(recursive: true));
    peer = _Duplex();
    original = peer.bank.toList();
    peer.onWrite = peer.respond;
    route = MidiTransport(
      driver: peer,
      openWireless: (_, _) => throw UnsupportedError('offline'),
      scanWireless: (_) => throw UnsupportedError('offline'),
    );
    catalog = Catalog(root: root);
    await catalog.open();
    studio = Workstation(catalog, route, root: root);
    addTearDown(() async {
      studio.dispose();
      catalog.dispose();
      await peer.sources.close();
      await peer.setup.close();
    });
    await route.refresh();
    await route.connect('A', 'A');
    await Future<void>.delayed(Duration.zero);
    expect(peer.writes.map((m) => m.bytes), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
    expect(route.verifiedIdentity?.firmware, 'TEST');
    expect(route.allowsStore, isTrue);
    expect(route.allowsPower || route.allowsRecall, isFalse);
  });

  test(
    'a speaker plug cannot authorize generic writes of stored power',
    () async {
      peer.filter = (request, reply) =>
          request.command == 0x10 ? GmSysex.reportConfig([0, 0, 36, 1]) : reply;
      await route.send(GmSysex.requestConfig());
      expect(route.allowsPower, isFalse);
      await studio.amp.refresh();
      await Future<void>.delayed(Duration.zero);
      await studio.amp.requestConfig();
      expect(route.allowsPower, isTrue);
      await pair();
      final changed = GmSysex.writePreset(0, _change(original.first, 31, 16));
      expect(() => route.prepareWrite([changed]), throwsStateError);
      expect(peer.stores, isEmpty);
    },
  );

  test('a reviewed power change requires the exact paired bank, including untouched slots', () async {
    final target = original.toList()..last = _soak(original.last, 0);
    final plan = TransferPlan(
      before: GmSysex.reportBank(original),
      target: GmSysex.reportBank(target),
      slot: 127,
    );
    expect(() => route.prepareTransfer(plan), throwsStateError);
    peer.bank[1] = _change(original[1], 26);
    await pair();
    expect(() => route.prepareTransfer(plan), throwsStateError);
    expect(peer.stores, isEmpty);
  });

  test(
    'a reviewed Speaker Off write cannot be swapped for a powered slot',
    () async {
      final plan = TransferPlan(
        before: GmSysex.reportBank(original),
        target: GmSysex.reportBank(
          original.toList()..last = _soak(original.last, 0),
        ),
        slot: 127,
      );
      await pair();
      expect(() => route.prepareWrite(plan.messages), throwsStateError);
      await pair();
      final permit = route.prepareTransfer(plan).authorize();
      await permit.exchange(GmSysex.requestBank());
      await permit.exchange(GmSysex.requestPreset(127));
      final other = GmSysex.writePreset(127, _soak(original.last, 4));
      await expectLater(permit.send(other), throwsStateError);
      expect(permit.active, isFalse);
      expect(peer.stores, isEmpty);
    },
  );

  for (final ordinal in [0, 4]) {
    test(
      'reviewed APP Store changes only stored Power Soak to ordinal $ordinal',
      () async {
        final before = GmSysex.reportBank(original);
        final next = _soak(original.last, ordinal);
        final target = GmSysex.reportBank(original.toList()..last = next);
        // A portable library has no raw backup. Store must merge its fields
        // into the actual destination, preserving all reserved bits.
        await catalog.add(Memory(fromDump(target, 'APP').library));
        studio.openLibrary(127);
        studio.arm();
        final start = peer.writes.length;
        final review = await studio.reviewBank(destination: 127);
        expect(review.plan.before, before);
        expect(review.plan.target, target);
        expect(review.plan.slots, [127]);
        expect(review.plan.changesPower, isTrue);
        expect(review.plan.changesOpaque, isFalse);
        expect(peer.stores, isEmpty);
        final reopened = Catalog(root: root);
        addTearDown(reopened.dispose);
        await reopened.open();
        expect(reopened.items.last.backup, isTrue);
        expect(reopened.items.last.dump, before);
        await review.commit((_) {});
        expect(peer.writes.skip(start).map((m) => m.bytes), [
          for (var i = 0; i < 3; i++) GmSysex.requestBank(),
          GmSysex.requestPreset(127),
          GmSysex.writePreset(127, next),
          GmSysex.requestPreset(127),
          GmSysex.requestBank(),
        ]);
        expect(peer.stores, [127]);
        expect(GmSysex.reportBank(peer.bank), target);
        expect(studio.amp.bankDump, target);
        expect((await studio.history()).single.verified, [127]);
      },
    );
  }

  test(
    'a conflicting slot preflight cannot be erased by requesting it again',
    () async {
      await pair();
      final permit = route.prepareWrite([write(127)]).authorize();
      await permit.exchange(GmSysex.requestBank());
      peer.bank[127] = _change(original[127], 26);
      await permit.exchange(GmSysex.requestPreset(127));
      peer.bank[127] = original[127];
      await permit.exchange(GmSysex.requestPreset(127));
      await expectLater(permit.send(write(127)), throwsStateError);
      expect(peer.stores, isEmpty);
    },
  );

  test('production Store 128 protects paired evidence and returns by full raw review', () async {
    final baseline = GmSysex.reportBank(original);
    final changed = GmSysex.reportBank(
      original.toList()..last = _change(original.last),
    );
    await studio.backup();
    final protectedIndex = catalog.items.length - 1;
    final reopened = Catalog(root: root);
    addTearDown(reopened.dispose);
    await reopened.open();
    expect(reopened.warnings, isEmpty);
    expect(reopened.items[protectedIndex].backup, isTrue);
    expect(reopened.items[protectedIndex].dump, baseline);
    await catalog.add(Memory(fromDump(changed, 'APP').library));
    studio.openLibrary(127);
    studio.arm();
    for (final forward in [true, false]) {
      if (!forward) {
        await catalog.select(protectedIndex);
        studio.openLibrary();
        expect(catalog.locked, isTrue);
        expect(studio.transferData, baseline);
      }
      final before = forward ? baseline : changed;
      final desired = forward ? changed : baseline;
      final start = peer.writes.length;
      final review = await studio.reviewBank(destination: forward ? 127 : null);
      expect(review.plan.before, before);
      expect(review.plan.target, desired);
      expect(review.plan.slots, [127]);
      expect(review.plan.changesPower || review.plan.changesOpaque, isFalse);
      await reopened.open();
      expect(reopened.items.last.dump, before);
      expect(reopened.items.last.backup, isTrue);
      await review.commit((_) {});
      expect(peer.writes.skip(start).map((m) => m.bytes), [
        for (var i = 0; i < 3; i++) GmSysex.requestBank(),
        GmSysex.requestPreset(127),
        forward ? write(127) : GmSysex.writePreset(127, original.last),
        GmSysex.requestPreset(127),
        GmSysex.requestBank(),
      ]);
      expect(studio.amp.bankDump, desired);
      expect(GmSysex.reportBank(peer.bank), desired);
      final record = (await studio.history()).first;
      expect(record.complete, isTrue);
      expect(record.verified, [127]);
      expect(record.plan.before, before);
      expect(record.plan.target, desired);
      await expectLater(review.commit((_) {}), throwsStateError);
    }
    expect(peer.stores, [127, 127]);
    expect(catalog.items[protectedIndex].dump, baseline);
  });

  for (final power in [false, true]) {
    test(
      '128-slot ${power ? "Power Soak and Speaker Off" : "Reverb"} round trip through a reopened protected bank',
      () async {
        final baseline = GmSysex.reportBank(original);
        final changed = [
          for (final (i, preset) in original.indexed)
            power ? _soak(preset, (i + 1) % 5) : _change(preset),
        ];
        final target = GmSysex.reportBank(changed);
        final slots = List.generate(128, (i) => i);
        await studio.backup();
        final saved = catalog.items.length - 1;
        await catalog.add(fromDump(target, power ? 'Stored power' : 'Reverb'));
        studio.openLibrary();
        for (final restore in [false, true]) {
          if (restore) {
            await catalog.open();
            expect(catalog.warnings, isEmpty);
            await catalog.select(saved);
            studio.openLibrary();
            expect(catalog.locked, isTrue);
            expect(studio.transferData, baseline);
          }
          final before = restore ? target : baseline;
          final after = restore ? baseline : target;
          final first = peer.writes.length;
          final review = await studio.reviewBank();
          expect(review.plan.before, before);
          expect(review.plan.target, after);
          expect(review.plan.slots, slots);
          expect(review.plan.changesPower, power);
          expect(review.plan.changesOpaque, isFalse);
          expect(catalog.items.last.backup, isTrue);
          expect(catalog.items.last.dump, before);
          await review.commit((_) {});
          expect(peer.writes.skip(first).map((m) => m.bytes), [
            for (var i = 0; i < 3; i++) GmSysex.requestBank(),
            for (final i in slots) ...[
              GmSysex.requestPreset(i),
              GmSysex.writePreset(i, restore ? original[i] : changed[i]),
              GmSysex.requestPreset(i),
            ],
            GmSysex.requestBank(),
          ]);
          expect(GmSysex.reportBank(peer.bank), after);
          expect(studio.amp.bankDump, after);
          final record = (await studio.history()).first;
          expect(record.complete, isTrue);
          expect(record.verified, slots);
          expect(record.plan.before, before);
          expect(record.plan.target, after);
        }
        expect(peer.stores, [...slots, ...slots]);
        expect(catalog.items[saved].dump, baseline);
      },
    );
  }

  test('sparse APP review writes changed slots in order, retaining every opaque and power bit', () async {
    const indices = [0, 1, 63, 64, 127];
    final next = original.toList();
    for (final i in indices) {
      next[i] = _change(next[i]);
    }
    final target = GmSysex.reportBank(next);
    await catalog.add(Memory(fromDump(target, 'Sparse').library));
    studio.openLibrary();
    final review = await studio.reviewBank();
    expect(review.plan.slots, indices);
    expect(review.plan.messages, indices.map(write));
    await review.commit((_) {});
    expect(peer.stores, indices);
    expect(GmSysex.reportBank(peer.bank), target);
    expect((await studio.history()).single.verified, indices);
  });

  for (final fault in ['bare ACK', 'bad checksum']) {
    test('Workstation leaves Store 128 uncertain after $fault', () async {
      final next = original.toList()..last = _change(original.last);
      await catalog.add(
        Memory(fromDump(GmSysex.reportBank(next), 'APP').library),
      );
      studio.openLibrary(127);
      studio.arm();
      final review = await studio.reviewBank(destination: 127);
      peer.filter = (request, reply) {
        if (request.command != 0x40) return reply;
        if (fault == 'bare ACK') return [...reply.take(11), 0xf7];
        return reply.toList()..[11] ^= 1;
      };
      await expectLater(review.commit((_) {}), throwsStateError);
      expect(peer.stores, [127]);
      expect(studio.amp.bankDump, isNull);
      final record = (await studio.history()).single;
      expect(record.complete, isFalse);
      expect(record.uncertainSlot, 127);
      expect(record.verified, isEmpty);
      expect(record.plan.before, GmSysex.reportBank(original));
    });
  }

  for (final offset in [26, 27, 28, 29, 30]) {
    test(
      'protected raw bank cannot alter opaque byte $offset alongside a valid power change',
      () async {
        final mask = offset == 30 ? 64 : 1;
        final invalid = _change(original.last, offset, mask);
        final records = original.toList()
          ..[0] = _soak(original.first, 1)
          ..last = invalid;
        await catalog.add(fromDump(GmSysex.reportBank(records), 'Unsafe'));
        studio.openLibrary();
        final review = await studio.reviewBank();
        expect(review.plan.slots, [0, 127]);
        expect(review.plan.changesPower, isTrue);
        expect(review.plan.changesOpaque, isTrue);
        await expectLater(review.commit((_) {}), throwsStateError);
        expect(() => route.prepareTransfer(review.plan), throwsStateError);
        final blocked = GmSysex.writePreset(127, invalid);
        expect(() => route.prepareWrite([blocked]), throwsStateError);
        expect(() => route.prepareWrite([write(0), blocked]), throwsStateError);
        expect(peer.stores, isEmpty);
        expect(await studio.history(), isEmpty);
      },
    );
  }

  test('unsolicited, single, partial or differing copies never qualify as paired evidence', () async {
    void deny() =>
        expect(() => route.prepareWrite([write(127)]), throwsStateError);
    deny();
    await expectLater(route.send(write(127)), throwsStateError);
    final report = GmSysex.reportBank(original);
    peer.emit(report);
    peer.emit(report);
    deny();
    await route.send(GmSysex.requestBank());
    deny();
    peer.filter = (_, _) => null;
    await route.send(GmSysex.requestBank());
    deny();
    peer.emit(
      GmSysex.reportBank(original.toList()..[7] = _change(original[7], 26)),
    );
    deny();
    peer.filter = null;
    await route.send(GmSysex.requestBank());
    deny();
    await route.send(GmSysex.requestBank());
    final pending = route.prepareWrite([write(127)]);
    peer.emit(report);
    expect(pending.authorize, throwsStateError);
    expect(peer.stores, isEmpty);
  });

  test('paired evidence does not permit duplicates, reversed addresses, unchanged slots or panel writes', () async {
    await pair();
    expect(
      () => route.prepareWrite([write(5), write(5)]),
      throwsFormatException,
    );
    expect(
      () => route.prepareWrite([write(5), write(4)]),
      throwsFormatException,
    );
    expect(
      () => route.prepareWrite([GmSysex.writePreset(5, original[5])]),
      throwsStateError,
    );
    expect(
      () => route.prepareWrite([GmSysex.writeEditBuffer(original[5])]),
      throwsStateError,
    );
    expect(peer.stores, isEmpty);
  });

  for (final fault in [
    'no recheck',
    'changed bank',
    'missing preflight',
    'other address',
    'changed slot',
    'wrong reply',
    'wrong approved order',
  ]) {
    test('direct permit rejects $fault before handoff', () async {
      await pair();
      final permit = route.prepareWrite([write(0), write(127)]).authorize();
      Future<void> attempt() async {
        if (fault == 'changed bank') peer.bank[33] = _change(original[33]);
        if (fault != 'no recheck') await permit.exchange(GmSysex.requestBank());
        if (fault == 'changed slot') peer.bank[0] = _change(original[0], 29);
        if (fault == 'wrong reply') {
          peer.filter = (_, _) => GmSysex.reportPreset(3, original[3]);
        }
        if (fault != 'missing preflight') {
          await permit.exchange(
            GmSysex.requestPreset(fault == 'other address' ? 127 : 0),
          );
        }
        await permit.send(write(fault == 'wrong approved order' ? 127 : 0));
      }

      await expectLater(attempt(), throwsStateError);
      expect(peer.stores, isEmpty);
    });
  }

  for (final fault in [
    'missing ACK',
    'bare ACK',
    'bad checksum',
    'NAK',
    'duplicate ACK',
    'missing readback',
    'wrong readback address',
    'wrong readback data',
    'skipped readback',
  ]) {
    test('direct permit cannot advance after $fault', () async {
      await pair();
      final permit = route.prepareWrite([write(0), write(127)]).authorize();
      await permit.exchange(GmSysex.requestBank());
      await permit.exchange(GmSysex.requestPreset(0));
      peer.filter = (request, reply) {
        if (request.command == 0x40) {
          switch (fault) {
            case 'bare ACK':
              return [...reply.take(11), 0xf7];
            case 'missing ACK':
              return null;
            case 'bad checksum':
              return reply.toList()..[11] ^= 1;
            case 'NAK':
              return GmSysex.reportAck(false);
            case 'duplicate ACK':
              peer.emit(reply);
          }
        }
        if (request.command == 0 && request.slot == 0) {
          switch (fault) {
            case 'missing readback':
              return null;
            case 'wrong readback address':
              return GmSysex.reportPreset(1, original[1]);
            case 'wrong readback data':
              return GmSysex.reportPreset(0, original[0]);
          }
        }
        return reply;
      };
      Future<void> attempt() async {
        await permit.send(write(0));
        if (fault != 'skipped readback') {
          await permit.exchange(GmSysex.requestPreset(0));
        }
        await permit.exchange(GmSysex.requestPreset(127));
        await permit.send(write(127));
      }

      await expectLater(attempt(), throwsStateError);
      expect(peer.stores, [0]);
      expect(peer.bank.last.bytes, original.last.bytes);
    });
  }

  for (final revoke in [
    'topology',
    'panel',
    'disconnect',
    'program',
    'STORE',
    'permit',
  ]) {
    test('$revoke revokes a fully preflighted Store', () async {
      await pair();
      final permit = route.prepareWrite([write(127)]).authorize();
      await permit.exchange(GmSysex.requestBank());
      await permit.exchange(GmSysex.requestPreset(127));
      switch (revoke) {
        case 'topology':
          peer.setup.add(null);
        case 'panel':
          route.forgetPanel();
        case 'disconnect':
          await route.disconnect();
        case 'program':
          peer.emit(GmSysex.reportParameter(16, 123));
        case 'STORE':
          peer.emit([0xb0, 80, 127]);
          peer.emit([0xb0, 80, 0]);
        case 'permit':
          permit.close();
      }
      expect(permit.active, isFalse);
      await expectLater(permit.send(write(127)), throwsStateError);
      expect(peer.stores, isEmpty);
    });
  }
}
