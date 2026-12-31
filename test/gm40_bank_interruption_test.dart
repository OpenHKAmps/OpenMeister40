@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

// Keep just two changed destinations so a stray second Store is observable.
final _original = List.generate(
  128,
  (i) => GmPreset.fromBytes(List.filled(32, 0)..[1] = i),
);
final _target = _original.toList()
  ..[0] = _original[2]
  ..[1] = _original[3];

final _controls = <String, List<int>>{
  'Program Change': [0xc0, 46],
  'CC16': [0xb0, 16, 46],
  'native program': GmSysex.reportParameter(16, 46),
  'CC80': [0xb0, 80, 127],
  'native STORE': GmSysex.reportParameter(80, 127),
};

class _Peer {
  final driver = FakeMidiDriver();
  final bank = _original.toList();
  final writes = <int>[];
  late final Workstation studio;
  void Function(GmFrame)? beforeReply;

  void emit(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));

  Future<void> connect() async {
    final root = await Directory.systemTemp.createTemp('gm40-interruption-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = Catalog(root: root);
    await catalog.open();
    addTearDown(catalog.dispose);
    final midi = MidiTransport.rehearsal(driver: driver);
    studio = Workstation(catalog, midi, root: root);
    addTearDown(() async {
      studio.dispose();
      await driver.sources.close();
      await driver.setup.close();
    });
    driver.onWrite = (message) {
      final request = GmSysex.decode(message);
      beforeReply?.call(request);
      switch (request.command) {
        case 0:
          emit(
            GmSysex.reportPreset(
              request.slot,
              bank[request.slot],
              editBuffer: request.isEditBuffer,
            ),
          );
        case 1:
          emit(GmSysex.reportBank(bank));
        case 0x40:
          writes.add(request.slot);
          bank[request.slot] = request.preset;
          emit(GmSysex.reportAck(true));
        default:
          throw StateError('Unexpected command');
      }
    };
    await midi.refresh();
    await midi.connect('A', 'A');
    await Future<void>.delayed(Duration.zero);
    expect(studio.amp.panelCurrent, isTrue);
  }
}

void main() {
  for (final MapEntry(key: kind, value: event) in _controls.entries) {
    final store = kind == 'CC80' || kind == 'native STORE';

    test('$kind supersedes a reviewed bank even if state returns', () async {
      final peer = _Peer();
      await peer.connect();
      final studio = peer.studio;
      expect(studio.amp.panelCurrent, isTrue);
      final permit = studio.midi.beginLive(
        channel: studio.amp.channel,
        onRevoked: studio.amp.disableLive,
      );
      addTearDown(permit.close);
      studio.amp.enableLive(
        permit.send,
        onClose: permit.close,
        controllers: permit.controllers,
      );
      expect(permit.active, isTrue);
      final review = await studio.reviewBank();
      expect(permit.active, isFalse);
      expect(studio.amp.live, isFalse);
      expect(
        () => studio.midi.beginLive(channel: studio.amp.channel),
        throwsStateError,
      );
      peer.emit(event);
      expect(studio.amp.live, isFalse);
      expect(studio.amp.storeArmed, store);
      if (!store) expect(studio.amp.slot, 46);
      peer.emit(GmSysex.reportParameter(store ? 80 : 16, 0));
      expect(studio.amp.storeArmed, isFalse);
      final sent = peer.driver.writes.length;
      await expectLater(review.commit((_) {}), throwsStateError);
      expect(peer.driver.writes.length, sent);
      expect(peer.writes, isEmpty);
      expect(await studio.history(), isEmpty);
    });

    test(
      '$kind during slot verification stops before the next Store',
      () async {
        final peer = _Peer();
        await peer.connect();
        final studio = peer.studio;
        final review = await studio.reviewBank();
        expect(review.plan.slots.length, greaterThan(1));
        final first = review.plan.slots.first;
        final phases = <TransferProgress>[];
        peer.beforeReply = (request) {
          if (request.command == 0 && peer.writes.isNotEmpty) {
            peer.beforeReply = null;
            peer.emit(event);
            // The normal reply will still arrive after the interrupt.
          }
        };
        await expectLater(review.commit(phases.add), throwsStateError);
        expect(peer.writes, [first]);
        expect(phases.last.phase, TransferPhase.stopped);
        expect(phases.last.uncertainSlot, first);
        expect(phases.last.verified, isEmpty);
        expect(studio.amp.live, isFalse);
        expect(studio.amp.hasStoreSource, isFalse);
        expect(studio.amp.bankDump, isNull);
        expect(studio.amp.storeArmed, store);
        if (!store) {
          expect(studio.amp.slotKnown, isTrue);
          expect(studio.amp.slot, 46);
        } else {
          await expectLater(studio.reviewBank(), throwsStateError);
          peer.emit(GmSysex.reportParameter(80, 0));
          expect(studio.amp.storeArmed, isFalse);
        }
        final entry = (await studio.history()).single;
        expect(entry.uncertainSlot, first);
        expect((await studio.inspectTransfer(entry)).applied, [first]);
        expect(peer.writes, [first]);
      },
    );
  }

  test('native program between matching bank reads prevents review', () async {
    final peer = _Peer();
    await peer.connect();
    peer.beforeReply = (request) {
      if (request.command == 1) {
        peer.beforeReply = null;
        peer.emit(GmSysex.reportParameter(16, 19));
      }
    };
    await expectLater(peer.studio.reviewBank(), throwsStateError);
    expect(peer.studio.amp.slot, 19);
    expect(peer.writes, isEmpty);
  });

  test(
    'host parameter echoes and ordinary panel reports cannot veto a review',
    () async {
      final peer = _Peer();
      await peer.connect();
      final review = await peer.studio.reviewBank(destination: 19);
      void emit() {
        peer.emit(GmSysex.writeParameter(16, 77));
        peer.emit(GmSysex.writeParameter(80, 127));
        peer.emit(GmSysex.reportParameter(56, 35));
      }

      emit();
      peer.beforeReply = (_) => emit();
      await review.commit((_) {});
      expect(peer.writes, [19]);
    },
  );

  test(
    'standalone engine refuses program or STORE input before dispatch',
    () async {
      final plan = TransferPlan(
        before: GmSysex.reportBank(_original),
        target: GmSysex.reportBank(_target),
      );
      for (final event in [
        ..._controls.values,
        [0xb0, 80, 0],
        GmSysex.reportParameter(80, 0),
      ]) {
        late BankTransfer transfer;
        final sent = <List<int>>[];
        transfer = BankTransfer(
          plan,
          isCurrent: () => true,
          send: (bytes) async {
            sent.add(bytes);
            final request = GmSysex.decode(bytes);
            if (request.command == 1) {
              transfer.receive(plan.before);
            } else if (request.command == 0) {
              transfer.receive(event);
              transfer.receive(GmSysex.reportPreset(0, _original[0]));
            } else {
              throw StateError('Unexpected write');
            }
          },
        );
        final result = await transfer.run();
        expect(result.success, isFalse);
        expect(result.uncertainSlot, isNull);
        expect(sent, [GmSysex.requestBank(), GmSysex.requestPreset(0)]);
      }
    },
  );
}
