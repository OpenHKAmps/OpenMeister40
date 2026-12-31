@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

void main() {
  late SimulatedAmp model;
  late List<int> first, second;
  setUp(() {
    model = SimulatedAmp();
    first = model.exchange(GmSysex.requestBank());
    model.exchange([0xb0, 56, 93]);
    model.store(0);
    second = model.exchange(GmSysex.requestBank());
    expect(first, isNot(second));
  });

  group('GM40 report boundaries', () {
    late AmpSession amp;
    setUp(() => amp = AmpSession(timeout: const Duration(milliseconds: 90)));
    tearDown(() => amp.dispose());

    test('accept one bank only after both dispatch and delivery', () async {
      final gate = Completer<void>();
      amp.connect((request) async {
        expect(request, GmSysex.requestBank());
        amp.receive(first);
        await gate.future;
      });
      amp.receive(second);
      expect(amp.bankDump, isNull);
      void inject() {
        amp.removeListener(inject);
        if (amp.reading) amp.receive(second);
      }

      amp.addListener(inject);
      final read = amp.requestBank();
      amp.removeListener(inject);
      expect(amp.bankDump, isNull);
      gate.complete();
      await read;
      expect(amp.bankDump, first);
      amp.receive(second);
      expect(amp.bankDump, first);
    });

    test(
      'duplicate, failed and late replies preserve the last cache',
      () async {
        var count = 0;
        amp.connect((request) async {
          switch (++count) {
            case 1:
              amp.receive(first);
            case 2:
              amp.receive(second);
              amp.receive(second);
            case 3:
              amp.receive(second);
              throw StateError('driver rejected handoff');
          }
        });
        await amp.requestBank();
        for (final reason in ['Duplicate', 'rejected', 'Timed out']) {
          await amp.requestBank();
          expect(amp.error, contains(reason));
          amp.receive(second);
          expect(amp.bankDump, first);
        }
      },
    );

    test('STORE even briefly armed aborts a pair', () async {
      amp.connect((request) async {
        amp.receive(first);
        amp.receive([0xb0, 80, 127]);
        amp.receive([0xb0, 80, 0]);
      });
      await expectLater(amp.readMatchingBank(), throwsStateError);
      expect(amp.bankDump, isNull);
      expect(amp.reading, isFalse);
    });

    test('a delayed handoff cannot advance a pair across routes', () async {
      final gate = Completer<void>();
      amp.connect((request) async {
        amp.receive(first);
        await gate.future;
      });
      final result = expectLater(amp.readMatchingBank(), throwsStateError);
      var replacementReads = 0;
      amp.connect((request) async {
        replacementReads++;
        amp.receive(second);
      });
      gate.complete();
      await result;
      expect(replacementReads, 0);
      await amp.requestBank();
      expect(amp.bankDump, second);
    });

    test('stale recall and late panel data cannot restore Store', () async {
      final edit = model.exchange(GmSysex.requestEditBuffer());
      var reply = true;
      amp.connect((request) async {
        if (reply) amp.receive(model.exchange(request));
      });
      await amp.refresh();
      expect(amp.slotKnown, isFalse);
      amp.receive([0xc0, 40]);
      amp.receive([0xc0, 41]);
      amp.receive(model.exchange(GmSysex.requestPreset(40)));
      amp.receive(edit);
      expect(amp.slot, 41);
      expect(amp.slotKnown, isTrue);
      expect(amp.hasStoreSource, isFalse);
      amp.receive(model.exchange(GmSysex.requestPreset(41)));
      expect(amp.hasStoreSource, isFalse);
      model.exchange([0xc0, 41]);
      await amp.refresh();
      expect(amp.hasStoreSource, isTrue);
      amp.receive([0xb0, 16, 13]);
      expect(amp.slot, 13);
      expect(amp.panelCurrent, isFalse);
      reply = false;
      await amp.refresh();
      amp.receive(edit);
      expect(amp.hasStoreSource, isFalse);
      reply = true;
      await amp.refresh();
      expect(amp.panelCurrent, isTrue);
    });

    test('a PC supersedes an edit-buffer request already in flight', () async {
      amp.connect((request) async {
        amp.receive([0xc0, 71]);
        amp.receive(model.exchange(request));
      });
      await amp.refresh();
      expect(amp.error, contains('Program changed'));
      expect(amp.slot, 71);
      expect(amp.panelCurrent, isFalse);
      expect(() => amp.enableLive((_) async {}), throwsStateError);
      amp.receive(model.exchange(GmSysex.requestPreset(71)));
      expect(amp.panelCurrent, isFalse);
      expect(amp.hasStoreSource, isFalse);
    });

    test('preview cannot become the sounding program on refresh', () async {
      amp.connect((request) async => amp.receive(model.exchange(request)));
      await amp.requestBank();
      amp.select(71);
      expect(amp.slotKnown, isTrue);
      await amp.refresh();
      expect(amp.slotKnown, isFalse);
      model.exchange([0xc0, 22]);
      amp.receive([0xc0, 22]);
      amp.select(71);
      await amp.refresh();
      expect(amp.slot, 22);
      expect(amp.slotKnown, isTrue);
    });
  });

  group('GM40 fake driver', () {
    late Directory root;
    late Workstation studio;
    late MidiTransport midi;
    late FakeMidiDriver driver;
    void inject(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));

    Future<void> connect({bool rehearsal = false}) async {
      root = await Directory.systemTemp.createTemp('gm40-session');
      driver = FakeMidiDriver();
      midi = rehearsal
          ? MidiTransport.rehearsal(driver: driver)
          : MidiTransport(driver: driver);
      final catalog = Catalog(root: root);
      await catalog.open();
      studio = Workstation(catalog, midi, root: root);
      driver.onWrite = (request) => inject(model.exchange(request));
      await midi.refresh();
      await midi.connect('A', 'A');
      await Future<void>.delayed(Duration.zero);
    }

    tearDown(() async {
      studio.dispose();
      await driver.sources.close();
      await driver.setup.close();
      await root.delete(recursive: true);
      for (final message in driver.writes) {
        expect(GmSysex.isReadRequest(message.bytes), isTrue);
      }
    });

    test('a failed pair publishes neither reply nor a new backup', () async {
      await connect();
      await studio.backup();
      expect(studio.amp.bankDump, second);
      final count = studio.catalog.items.length;
      var requests = 0;
      driver.onWrite = (request) {
        expect(request, GmSysex.requestBank());
        expect(studio.amp.bankDump, second);
        inject(++requests == 1 ? second : first);
      };
      await expectLater(studio.backup(), throwsStateError);
      expect(requests, 2);
      expect(studio.amp.bankDump, second);
      expect(studio.catalog.items, hasLength(count));
      final reopened = Catalog(root: root);
      await reopened.open();
      expect(reopened.items.last.dump, second);
    });

    test(
      'hotplug revokes Live and ignores a reused ID with a new name',
      () async {
        await connect(rehearsal: true);
        final session = studio.amp;
        inject([0xc0, 21]);
        inject(model.exchange([0xc0, 21]));
        expect(session.panelCurrent, isFalse);
        await session.refresh();
        expect(session.panelCurrent, isTrue);
        final permit = midi.beginLive(
          channel: session.channel,
          onRevoked: session.disableLive,
        );
        addTearDown(permit.close);
        session.enableLive(
          permit.send,
          onClose: permit.close,
          controllers: permit.controllers,
        );
        expect(permit.active, isTrue);
        studio.arm();
        final generation = session.routeGeneration;
        Future<void> change() async {
          driver.setup.add(null);
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }

        driver.names.remove('A');
        await change();
        expect(midi.connected, isFalse);
        expect(studio.storing, isFalse);
        expect(session.live, isFalse);
        expect(permit.active, isFalse);
        driver.names['A'] = 'Different';
        await change();
        await studio.retryConnection();
        expect(midi.connected, isFalse);
        driver.names['A'] = 'Interface';
        await change();
        expect(midi.connected, isFalse);
        await studio.retryConnection();
        await Future<void>.delayed(Duration.zero);
        expect(midi.connected, isTrue);
        expect(session.routeGeneration, greaterThan(generation));
        expect(session.panelCurrent, isTrue);
        expect(session.slotKnown, isFalse);
        expect(session.slot, 0);
        expect(session.live, isFalse);
        expect(driver.writes.map((e) => e.bytes), [
          GmSysex.requestEditBuffer(), // Initial connection.
          GmSysex.requestEditBuffer(), // Explicit read after external recall.
          GmSysex.requestEditBuffer(), // Reconnected.
        ]);
      },
    );
  });
}
