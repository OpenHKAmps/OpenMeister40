@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

void main() {
  late Directory root;
  late Workstation studio;
  late FakeMidiDriver driver;
  late List<GmPreset> bank;
  late Catalog catalog;
  int writes = 0;
  setUp(() async {
    writes = 0;
    root = await Directory.systemTemp.createTemp('workflow');
    driver = FakeMidiDriver();
    final midi = MidiTransport.rehearsal(driver: driver);
    catalog = Catalog(root: root);
    await catalog.open();
    studio = Workstation(catalog, midi, root: root);
    final amp = SimulatedAmp();
    bank = GmSysex.decode(amp.exchange(GmSysex.requestBank())).bank.toList();
    driver.onWrite = (bytes) {
      final frame = GmSysex.decode(bytes);
      final List<int> reply;
      if (frame.command == 0x40) {
        writes++;
        bank[frame.slot] = frame.preset;
        reply = GmSysex.reportAck(true);
      } else if (frame.command == 1) {
        reply = GmSysex.reportBank(bank);
      } else if (frame.command == 0 && !frame.isEditBuffer) {
        reply = GmSysex.reportPreset(frame.slot, bank[frame.slot]);
      } else {
        reply = amp.exchange(bytes);
      }
      driver.sources.add((id: 'A', bytes: reply));
    };
    await midi.refresh();
    await midi.connect('A', 'A');
    await Future<void>.delayed(Duration.zero);
    expect(studio.amp.panelCurrent, isTrue);
  });
  tearDown(() async {
    studio.dispose();
    await driver.sources.close();
    await driver.setup.close();
    await root.delete(recursive: true);
  });

  test(
    'external recall revokes live and stale Store until panel or preview',
    () async {
      await studio.amp.requestBank();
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
      driver.sources.add((id: 'A', bytes: [0xc0, 42]));
      expect(studio.amp.live, isFalse);
      expect(permit.active, isFalse);
      expect(studio.arm, throwsStateError);
      await expectLater(studio.reviewBank(destination: 12), throwsStateError);
      studio.recall(42);
      studio.arm();
      expect(studio.storing, isTrue);
      expect(writes, 0);
    },
  );

  test(
    'review captures a durable backup and cancellation cannot write',
    () async {
      final original = GmSysex.reportBank(bank);
      final review = await studio.reviewBank(destination: 127);
      expect(review.plan.slots, [127]);
      final reopened = Catalog(root: root);
      await reopened.open();
      expect(reopened.items.last.backup, isTrue);
      expect(reopened.items.last.dump, original);
      review.cancel();
      await expectLater(review.commit((_) {}), throwsStateError);
      expect(writes, 0);
    },
  );

  test('confirmed store checks the whole bank, retains the target and recovers after restart', () async {
    studio.edit(56, 89);
    final review = await studio.reviewBank(destination: 91);
    await review.commit((_) {});
    expect(writes, 1);
    expect(studio.amp.panelCurrent, isFalse);
    expect(studio.amp.bankDump, review.plan.target);
    final record = (await studio.history()).single;
    expect(record.complete, isTrue);
    expect((await studio.inspectTransfer(record)).applied, [91]);
    final compare = await studio.reviewBank(compareOnly: true);
    await expectLater(compare.commit((_) {}), throwsStateError);
    expect(writes, 1);
  });

  test(
    'stale confirmation stops on a changed baseline before any write',
    () async {
      final review = await studio.reviewBank();
      bank[12] = bank[42];
      await expectLater(review.commit((_) {}), throwsStateError);
      expect(writes, 0);
    },
  );

  test('changed slots only across an entire APP bank', () async {
    final review = await studio.reviewBank();
    await review.commit((_) {});
    expect(writes, review.plan.slots.length);
    expect(writes, greaterThan(120));
    expect(GmSysex.reportBank(bank), review.plan.target);
    expect((await studio.history()).single.complete, isTrue);
  });
}
