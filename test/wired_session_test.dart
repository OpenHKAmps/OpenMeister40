@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

/// The first wired Mac session lost its identity inquiry to a port setup
/// notification. Exercise the normal startup sequence and its failure paths
/// with a synthetic peer, without issuing any platform MIDI calls.
class _StartingDriver extends FakeMidiDriver {
  _StartingDriver() {
    onWrite = (message) {
      if (GmIdentity.isRequest(message)) {
        if (answer) emit(_identity);
        return;
      }
      if (ignoreConfig && listEquals(message, GmSysex.requestConfig())) return;
      if (listEquals(message, GmSysex.requestEditBuffer())) {
        panels++;
        if (panels <= interrupted) setup.add(null);
      }
      emit(model.exchange(message));
    };
  }

  static const _identity = [
    240,
    126,
    0,
    6,
    2,
    0,
    32,
    68,
    16,
    0,
    9,
    0,
    49,
    46,
    49,
    54,
    247,
  ];
  final model = SimulatedAmp();
  int panels = 0;
  int interrupted = 1;
  bool answer = true;
  bool ignoreConfig = false;

  void emit(List<int> bytes) => sources.add((id: 'A', bytes: bytes));

  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Adapter',
      canReceive: true,
      canSend: true,
      wired: true,
      connected: opened.contains('A'),
    ),
  ];
}

void main() {
  void scenario(
    String name,
    Future<void> Function(WidgetTester, Workstation, _StartingDriver) body,
  ) {
    testWidgets(name, (tester) async {
      final dir = Directory.systemTemp.createTempSync('wired-session-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final catalog = Catalog(root: dir);
      await tester.runAsync(catalog.open);
      final driver = _StartingDriver();
      final midi = MidiTransport(driver: driver);
      final studio = Workstation(catalog, midi, root: dir);
      try {
        await midi.refresh();
        await body(tester, studio, driver);
      } finally {
        studio.dispose();
        catalog.dispose();
        await driver.setup.close();
        await driver.sources.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  scenario('factory import validates and isolates the read-only reference', (
    tester,
    studio,
    driver,
  ) async {
    final request = GmSysex.requestFactoryBank();
    expect(request, [240, 0, 32, 68, 0, 16, 0, 9, 0, 17, 28, 247]);
    expect(GmSysex.isReadRequest(request), isTrue);
    await expectLater(studio.importFactoryPresets(), throwsStateError);
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    await studio.amp.requestBank();
    final user = studio.amp.bankDump!.toList();
    final active = studio.catalog.current;
    final before = studio.amp.rawValues;
    final reply = user.toList();
    reply[9] = 0x51;
    reply[11] ^= 1;
    reply[4106] ^= 0x11;
    final frame = GmSysex.decode(reply);
    expect(frame.factoryBank, hasLength(128));
    expect(() => frame.bank, throwsStateError);
    expect(GmSysex.isReadRequest(reply), isFalse);
    expect(() => GmSysex.decode([...reply]..[11] ^= 1), throwsFormatException);
    final malformed = [...reply]
      ..[10] ^= 2
      ..[4106] ^= 2;
    expect(() => GmSysex.decode(malformed), throwsFormatException);
    driver.writes.clear();
    driver.onWrite = (bytes) {
      expect(bytes, request);
      driver.emit(user);
      driver.emit(reply);
    };
    expect(await tester.runAsync(studio.importFactoryPresets), isTrue);
    expect(await studio.importFactoryPresets(), isFalse);
    expect(driver.writes, hasLength(2));
    expect(studio.catalog.current, same(active));
    final reference = studio.catalog.references.single;
    expect(reference.readOnly, isTrue);
    final saved = studio.catalog.items.singleWhere(
      (m) => m.factoryReport != null,
    );
    final reopened = Memory.parse(saved.serialize());
    expect(reopened.factoryReport, reply);
    expect(reopened.dump, isNull);
    expect(reopened.backup, isFalse);
    expect(
      () => Memory(reference, factoryReport: Uint8List.fromList(user)),
      throwsFormatException,
    );
    final otherFactory = [...reply]
      ..[11] ^= 1
      ..[4106] ^= 1;
    expect(
      () => Memory(reference, factoryReport: Uint8List.fromList(otherFactory)),
      throwsFormatException,
    );
    expect(reference.presets.first.toSysex(), frame.factoryBank.first.values);
    expect(studio.amp.rawValues, before);
    expect(studio.amp.bankDump, user);
    expect(studio.previous, isNull);
  });

  test(
    'a late factory reply cannot populate either bank after disconnect',
    () async {
      final amp = AmpSession();
      addTearDown(amp.dispose);
      final gate = Completer<void>();
      amp.connect((_) => gate.future);
      final pending = amp.readFactoryBank();
      amp.disconnect();
      gate.complete();
      await expectLater(pending, throwsStateError);
      expect(amp.bankDump, isNull);
    },
  );

  scenario('routine settings checks are silent but retain the read lock', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    final amp = studio.amp;
    final baseline = amp.config;
    var notifications = 0;
    studio.addListener(() => notifications++);
    // A synchronous answer can arrive before the output driver releases.
    await tester.pump(const Duration(seconds: 5));
    expect(amp.config, same(baseline));
    expect(notifications, 0);

    driver.ignoreConfig = true;
    await tester.pump(const Duration(seconds: 5));
    expect(amp.busy, isTrue);
    expect(amp.readingSettings, isTrue);
    expect(amp.foregroundReading, isFalse);
    expect(amp.foregroundBusy, isFalse);
    expect(studio.enableLive, throwsStateError);
    expect(() => amp.prepareMute(true), throwsStateError);
    expect(notifications, 0);
    driver.emit(driver.model.exchange(GmSysex.requestConfig()));
    await tester.pump();
    expect(amp.connectionCheck, isNull);
    expect(amp.busy, isFalse);
    expect(notifications, 0);
    expect(driver.writes.map((e) => e.bytes), [
      GmSysex.requestConfig(),
      GmSysex.requestConfig(),
    ]);
  });

  scenario('a matching status still resolves uncertain mute feedback', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    final amp = studio.amp;
    final baseline = amp.config;
    expect(amp.reportedMute, isFalse);
    driver.emit([0xb0, 9, 127]);
    expect(amp.reportedMute, isNull);
    var changes = 0;
    studio.addListener(() => changes++);
    await tester.pump(const Duration(seconds: 5));
    expect(amp.config, same(baseline));
    expect(amp.reportedMute, isFalse);
    expect(changes, 1);
  });

  scenario('an explicit status read can join a pending check', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.ignoreConfig = true;
    driver.writes.clear();
    await tester.pump(const Duration(seconds: 5));
    final amp = studio.amp;
    expect(amp.connectionCheck, isNotNull);
    final manual = amp.requestConfig();
    expect(amp.foregroundReading, isTrue);
    driver.emit(driver.model.exchange(GmSysex.requestConfig()));
    await manual;
    expect(amp.foregroundReading, isFalse);
    expect(amp.busy, isFalse);
    expect(driver.writes.single.bytes, GmSysex.requestConfig());
  });

  scenario('timed-out check drops a pending action without replay', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.ignoreConfig = true;
    driver.writes.clear();
    await tester.pump(const Duration(seconds: 5));
    final action = studio.waitForConnectionCheck().then(
      (_) => studio.enableLive(),
    );
    final rejected = expectLater(action, throwsStateError);
    await tester.pump(const Duration(seconds: 2));
    await rejected;
    expect(studio.midi.verifiedIdentity, isNull);
    expect(studio.amp.live, isFalse);
    driver.ignoreConfig = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(studio.midi.verifiedIdentity, isNotNull);
    expect(studio.amp.live, isFalse);
    expect(
      driver.writes.every(
        (w) => GmSysex.isReadRequest(w.bytes) || GmIdentity.isRequest(w.bytes),
      ),
      isTrue,
    );
  });

  scenario('all 11 native levels keep odd steps through Live and Revert', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    driver.writes.clear();
    final amp = studio.amp;
    final before = amp.rawValues;
    final after = {
      ...before,
      for (final field in nativeLevelFields) field: before[field]! ^ 1,
    };
    for (final field in nativeLevelFields) {
      studio.editNativeLevel(field, after[field]!);
      await tester.pump();
      expect(amp.values[field], before[field]! >> 1);
    }
    expect(amp.rawValues, after);
    expect(
      driver.writes.where((w) => w.bytes.first == 0xf0).map((w) => w.bytes),
      [
        for (final field in nativeLevelFields)
          GmSysex.writeParameter(field, after[field]!),
      ],
    );
    await amp.revertTone(amp.toneRevert!);
    await tester.pump();
    expect(amp.rawValues, before);
    await amp.revertTone(amp.toneRevert!);
    await tester.pump();
    expect(amp.rawValues, after);
    final panel = driver.model.exchange(GmSysex.requestEditBuffer());
    expect(GmSysex.decode(panel).preset.values, after);
  });

  scenario(
    'invalid or unrelated native values abort before any audition output',
    (tester, studio, driver) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      studio.enableLive();
      driver.writes.clear();
      final tone = studio.app.values;
      for (final levels in [
        {30: 0},
        {4: 0},
        {31: 0},
        {29: 256},
        {21: -1},
        {21: (tone[21]! ^ 1) << 1},
      ]) {
        await expectLater(
          studio.amp.audition(tone, nativeLevels: levels),
          throwsArgumentError,
        );
      }
      expect(driver.writes, isEmpty);
      expect(studio.amp.live, isTrue);
    },
  );

  scenario('Delay Time keeps its low bit through Live, Revert and Redo', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.emit(GmSysex.reportParameter(4, 106));
    driver.writes.clear();
    studio.editDelayTime(13);
    expect(studio.amp.rawValues[4], 13);
    studio.enableLive();
    expect(studio.amp.rawValues[4], 106);
    expect(driver.writes, isEmpty);
    final start = studio.amp.rawValues;
    final bypass = studio.amp.values[53];
    studio.editDelayTime(107);
    await tester.pump();
    expect(studio.amp.values[4], 53);
    expect(studio.amp.toneRevert!.controls, [4]);
    await studio.amp.revertTone(studio.amp.toneRevert!);
    expect(studio.amp.rawValues, start);
    await studio.amp.revertTone(studio.amp.toneRevert!);
    expect(studio.amp.rawValues, {...start, 4: 107});
    expect(studio.amp.values[53], bypass);
    expect(driver.writes.map((event) => event.bytes), [
      for (final code in [107, 106, 107]) GmSysex.writeParameter(4, code),
    ]);
    studio.amp.disableLive();
    studio.editDelayTime(255);
    await tester.pump();
    expect(driver.writes, hasLength(3));
  });

  scenario('native delay cannot bypass a grant or survive revocation', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final midi = studio.midi;
    await midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    final restricted = midi.beginLive(channel: 1, controllers: {29});
    await expectLater(restricted.sendDelayTime(107), throwsStateError);
    expect(restricted.active, isFalse);
    for (final id in [4, 9, 30, 56]) {
      final plain = midi.beginLive(channel: 1);
      await expectLater(
        plain.send(GmSysex.writeParameter(id, 1)),
        throwsStateError,
      );
      await expectLater(
        midi.send(GmSysex.writeParameter(id, 1)),
        throwsStateError,
      );
    }
    final grant = midi.beginLive(channel: 1, controllers: {4});
    await expectLater(grant.sendDelayTime(-1), throwsRangeError);
    await expectLater(grant.sendDelayTime(256), throwsRangeError);
    expect(driver.writes, isEmpty);
    final barrier = Completer<void>();
    driver.onWrite = (_) => barrier.future;
    final first = expectLater(grant.sendDelayTime(13), throwsStateError);
    final queued = expectLater(grant.sendDelayTime(107), throwsStateError);
    expect(driver.writes.single.bytes, GmSysex.writeParameter(4, 13));
    driver.emit([0xb0, 80, 127]);
    expect(grant.active, isFalse);
    barrier.complete();
    await Future.wait([first, queued]);
    expect(driver.writes, hasLength(1));
  });

  scenario('Audition uses one native time write and verifies the panel', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    await studio.amp.requestConfig();
    studio.enableLive();
    driver.writes.clear();
    final tone = {...studio.app.values, 4: 53};
    await expectLater(
      studio.amp.audition(tone, delayCode: 13),
      throwsArgumentError,
    );
    expect(driver.writes, isEmpty);
    await studio.amp.audition(tone, delayCode: 107);
    await tester.pump();
    final bytes = driver.writes.map((w) => w.bytes);
    expect(bytes.where((b) => b.first == 0xf0), [
      GmSysex.writeParameter(4, 107),
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
    ]);
    expect(bytes.where((b) => b.first == 0xb0 && b[1] == 4), isEmpty);
    expect(studio.amp.rawValues[4], 107);
    expect(studio.amp.live, isFalse);
  });

  scenario('Live type-only Revert preserves odd and even rates without CC26', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    for (final rate in [16, 17]) {
      driver.writes.clear();
      driver.model.load({...studio.amp.rawValues, 12: rate});
      driver.emit(GmSysex.reportParameter(12, rate));
      expect(studio.amp.values[26], rate * 2);
      studio.edit(26, 127);
      studio.enableLive();
      expect(driver.writes, isEmpty);
      studio.edit(12, 96);
      await tester.pump();
      expect(studio.amp.rawValues[12], 192 + rate);
      expect(studio.amp.toneRevert!.controls, [12]);
      await studio.amp.revertTone(studio.amp.toneRevert!);
      await tester.pump();
      expect(studio.amp.rawValues[12], rate);
      await studio.amp.revertTone(studio.amp.toneRevert!);
      await tester.pump();
      expect(studio.amp.rawValues[12], 192 + rate);
      expect(driver.writes.map((event) => event.bytes), [
        [0xb0, 12, 104],
        [0xb0, 12, 8],
        [0xb0, 12, 104],
      ]);
      studio.amp.disableLive();
    }
  });

  for (final source in ['local', 'selected channel', 'other channel']) {
    scenario('Store on $source expires stale evidence and recovers safely', (
      tester,
      studio,
      driver,
    ) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      studio.enableLive();
      driver.writes.clear();
      final status = source == 'other channel' ? 0xb1 : 0xb0;
      if (source == 'local') {
        studio.arm();
        // Choosing a local destination alone need not pause the heartbeat.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(seconds: 5));
        }
        expect(studio.midi.verifiedIdentity, isNotNull);
        expect(
          driver.writes.map((w) => w.bytes),
          everyElement(GmSysex.requestConfig()),
        );
        driver.writes.clear();
        driver.ignoreConfig = true;
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(seconds: 3));
        expect(driver.writes.single.bytes, GmSysex.requestConfig());
        driver.writes.clear();
        driver.ignoreConfig = false;
      } else {
        driver.emit([status, 80, 127]);
      }
      await tester.pump(const Duration(seconds: 30));
      expect(driver.writes, isEmpty);
      expect(studio.midi.verifiedIdentity, isNull);
      expect(studio.amp.live, isFalse);
      expect(studio.enableLive, throwsStateError);
      expect(studio.storing, source == 'local');
      expect(studio.amp.storeArmed, source == 'selected channel');
      if (source == 'local') {
        studio.arm();
      } else {
        driver.emit([status ^ 1, 80, 0]);
        await tester.pump(const Duration(seconds: 6));
        expect(driver.writes, isEmpty);
        expect(studio.midi.storeArmed, isTrue);
        driver.emit([status, 80, 0]);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(driver.writes.map((w) => w.bytes), [
        GmSysex.requestEditBuffer(),
        GmIdentity.request(),
        GmSysex.requestConfig(),
      ]);
      expect(studio.midi.verifiedIdentity, isNotNull);
      expect(studio.amp.panelCurrent, isTrue);
      expect(studio.amp.live, isFalse);
    });
  }

  for (final blocker in ['settings handoff', 'local Store']) {
    scenario('Coalesce programs during $blocker and read after release', (
      tester,
      studio,
      driver,
    ) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      final gate = Completer<void>();
      if (blocker == 'local Store') {
        studio.arm();
      } else {
        final forward = driver.onWrite!;
        driver.onWrite = (message) async {
          if (listEquals(message, GmSysex.requestConfig())) await gate.future;
          await forward(message);
        };
        await tester.pump(const Duration(seconds: 5));
        expect(studio.amp.readingSettings, isTrue);
      }
      driver.writes.clear();
      for (final slot in [12, 23]) {
        final pc = [0xc0, slot];
        driver.model.exchange(pc);
        driver.emit(pc);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(driver.writes, isEmpty);
      expect(studio.amp.pendingProgram, 23);
      if (blocker == 'local Store') {
        studio.arm();
      } else {
        gate.complete();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(driver.writes.map((w) => w.bytes), [
        GmSysex.requestEditBuffer(),
        GmIdentity.request(),
        GmSysex.requestConfig(),
      ]);
      expect(studio.midi.verifiedIdentity, isNotNull);
      expect(studio.amp.panelCurrent, isTrue);
      expect(studio.amp.pendingProgram, isNull);
      expect(studio.amp.slot, 23);
      expect(studio.amp.values[56], 23);
    });
  }

  scenario('Filtered PC rechecks identity without adopting its program', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    driver.emit([0xc1, 23]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(studio.midi.verifiedIdentity, isNotNull);
    expect(studio.amp.panelCurrent, isTrue);
    expect(studio.amp.pendingProgram, isNull);
    expect(studio.amp.slotKnown, isFalse);
    expect(studio.amp.values[56], 0);
    expect(driver.writes.map((w) => w.bytes), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
  });

  for (final draft in [false, true]) {
    scenario('PC burst during settings heartbeat, monitor draft=$draft', (
      tester,
      studio,
      driver,
    ) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      if (draft) studio.edit(29, 71);
      driver.ignoreConfig = true;
      driver.writes.clear();
      await tester.pump(const Duration(seconds: 5));
      expect(studio.amp.readingSettings, isTrue);
      for (final slot in [17, 91]) {
        final pc = [0xc0, slot];
        driver.model.exchange(pc);
        driver.emit(pc);
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 200));
      expect(driver.writes.single.bytes, GmSysex.requestConfig());
      driver.ignoreConfig = false;
      // The delayed response still describes the previous program.
      driver.emit(GmSysex.reportConfig([0, 0, 4, 0]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(studio.amp.live, isFalse);
      if (draft) {
        expect(studio.amp.values[29], 71);
        expect(studio.amp.recoveredDraft, isTrue);
        expect(driver.writes, hasLength(1));
        return;
      }
      expect(driver.writes.map((w) => w.bytes), [
        GmSysex.requestConfig(),
        GmSysex.requestEditBuffer(),
        GmIdentity.request(),
        GmSysex.requestConfig(),
      ]);
      expect(studio.midi.verifiedIdentity, isNotNull);
      expect(studio.amp.panelCurrent, isTrue);
      expect(studio.amp.config?.globalEq, isFalse);
      expect(studio.amp.slot, 91);
      expect(studio.amp.values[56], 91);
    });
  }

  scenario('an addressed Compare does not interrupt Live or select a slot', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    driver.model.exchange([0xc0, 93]);
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    final original = studio.amp.rawValues;
    final identity = studio.midi.verifiedIdentity;
    driver.writes.clear();
    await studio.compare();
    expect(studio.comparisonSlot, 93);
    expect(studio.slotKnown, isFalse);
    expect(studio.amp.live, isTrue);
    expect(studio.midi.verifiedIdentity, same(identity));
    expect(studio.arm, throwsStateError);
    await studio.compare();
    expect(studio.rawValues, original);
    expect(studio.amp.live, isTrue);
    expect(driver.writes.single.bytes, GmSysex.requestPreset(93));
  });

  for (final action in [
    'edit',
    'exit',
    'switch APP',
    'program',
    'disconnect',
  ]) {
    scenario('a delayed compare reply cannot undo $action', (
      tester,
      studio,
      driver,
    ) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      driver.writes.clear();
      driver.onWrite = (_) {};
      final pending = studio.compare();
      await tester.pump();
      expect(driver.writes.single.bytes, GmSysex.requestPreset(0));
      switch (action) {
        case 'edit':
          studio.edit(56, 40);
        case 'exit':
          await studio.compare();
        case 'switch APP':
          studio.switchMemory();
        case 'program':
          driver.emit([0xc0, 4]);
        case 'disconnect':
          await studio.midi.disconnect();
      }
      driver.emit(driver.model.exchange(GmSysex.requestPreset(0)));
      await pending;
      expect(studio.comparing, isFalse);
      expect(studio.comparisonSlot, isNull);
      if (action == 'edit') expect(studio.values[56], 40);
      if (action == 'program') expect(studio.amp.pendingProgram, 4);
    });
  }

  for (final manualSlot in [23, 38]) {
    scenario('conflicting automatic PC read then manual panel $manualSlot', (
      tester,
      studio,
      driver,
    ) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      driver.writes.clear();
      driver.model.exchange([0xc0, 38]);
      driver.emit([0xc0, 23]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(driver.writes.single.bytes, GmSysex.requestEditBuffer());
      expect(studio.amp.error, contains('Program and panel differ'));
      expect(studio.slotKnown, isFalse);
      expect(studio.amp.panelCurrent, isFalse);
      expect(studio.midi.verifiedIdentity, isNull);

      driver.model.exchange([0xc0, manualSlot]);
      await studio.amp.refresh();
      await tester.pump();
      expect(studio.amp.panelCurrent, isTrue);
      expect(studio.amp.values[56], manualSlot);
      expect(studio.amp.live, isFalse);
      expect(studio.slotKnown, manualSlot == 23);
      if (manualSlot == 23) {
        expect(studio.slot, 23);
        expect(studio.amp.panelSlotHint, isNull);
      } else {
        expect(studio.amp.panelSlotHint, 38);
        expect(studio.compareTarget, 38);
      }
    });
  }

  scenario('silent DIN cable revokes Live and reconnects without replay', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    final respond = driver.onWrite;
    driver.onWrite = null;
    driver.writes.clear();
    await tester.pump(const Duration(seconds: 5));
    expect(driver.writes.single.bytes, GmSysex.requestConfig());
    await tester.pump(const Duration(seconds: 2));
    expect(studio.midi.connected, isTrue);
    expect(studio.midi.verifiedIdentity, isNull);
    expect(studio.amp.live, isFalse);
    expect(studio.amp.panelCurrent, isFalse);
    expect(studio.midi.retryProgress.value?.attempt, 1);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 2));
    driver.onWrite = respond;
    expect(studio.midi.retryProgress.value?.attempt, 2);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(studio.midi.retryProgress.value, isNull);
    expect(studio.midi.verifiedIdentity?.firmware, '1.16');
    expect(studio.amp.live, isFalse);
    expect(studio.amp.panelCurrent, isTrue);
    expect(driver.writes.map((w) => w.bytes), [
      GmSysex.requestConfig(),
      GmSysex.requestEditBuffer(),
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
  });

  scenario(
    'USB hotplug preserves monitor edits and requires a fresh panel for Live',
    (tester, studio, driver) async {
      driver.interrupted = 0;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      studio.edit(29, 71);
      driver.opened.clear();
      await studio.midi.refresh();
      expect(studio.midi.connected, isFalse);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(studio.midi.verifiedIdentity, isNotNull);
      expect(studio.amp.values[29], 71);
      expect(studio.amp.recoveredDraft, isTrue);
      expect(studio.midi.allowsLive, isFalse);
      await studio.amp.refresh();
      await tester.pump();
      expect(studio.amp.recoveredDraft, isFalse);
      expect(studio.midi.allowsLive, isTrue);
      expect(studio.amp.live, isFalse);
    },
  );

  scenario('powering on after a silent initial read starts a fresh handshake', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final respond = driver.onWrite;
    driver.onWrite = null;
    await studio.midi.connect('A', 'A');
    // Like the Web MIDI plugin, announce the port while opening, before
    // any reply. This interrupts the transport's first identity check.
    driver.setup.add(null);
    await tester.pump(const Duration(seconds: 8));
    expect(studio.midi.retryProgress.value?.attempt, 1);
    expect(studio.amp.awaitingRecovery, isTrue);
    driver.onWrite = respond;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(studio.midi.verifiedIdentity?.firmware, '1.16');
    expect(studio.amp.awaitingRecovery, isFalse);
    expect(studio.amp.config, isNotNull);
    expect(studio.amp.live, isFalse);
    expect(driver.writes.map((w) => w.bytes), [
      GmSysex.requestEditBuffer(),
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
  });

  scenario('a silent amp stops after three checks and manual retry resets it', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final respond = driver.onWrite;
    driver.onWrite = null;
    final midi = studio.midi;
    final progress = midi.retryProgress;
    await midi.connect('A', 'A');
    await tester.pump(studio.amp.timeout);
    for (var attempt = 1; attempt <= 3; attempt++) {
      expect(progress.value?.attempt, attempt);
      expect(progress.value?.isPanel, isTrue);
      expect(progress.value?.secondsRemaining, 5);
      await tester.pump(const Duration(seconds: 4));
      expect(progress.value?.secondsRemaining, 1);
      expect(driver.writes, hasLength(attempt));
      await tester.pump(const Duration(seconds: 1));
      expect(progress.value?.running, isTrue);
      expect(driver.writes, hasLength(attempt + 1));
      await tester.pump(const Duration(seconds: 2));
    }
    expect(progress.value?.exhausted, isTrue);
    driver.onWrite = respond;
    driver.setup.add(null);
    await tester.pump(const Duration(minutes: 1));
    expect(
      driver.writes.map((m) => m.bytes),
      List.filled(4, GmSysex.requestEditBuffer()),
    );
    expect(midi.verifiedIdentity, isNull);
    await studio.retryConnection();
    await tester.pump();
    expect(progress.value, isNull);
    expect(midi.verifiedIdentity?.firmware, '1.16');
    expect(studio.amp.live, isFalse);
    expect(driver.writes.skip(4).map((m) => m.bytes), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
    driver.onWrite = null;
    await tester.pump(const Duration(seconds: 7));
    expect(progress.value?.attempt, 1);
    await midi.disconnect();
    await tester.pump(const Duration(minutes: 1));
    expect(progress.value, isNull);
    expect(driver.writes, hasLength(8));
  });

  scenario('Store pauses the panel countdown without spending a retry', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final respond = driver.onWrite;
    driver.onWrite = null;
    final midi = studio.midi;
    await midi.connect('A', 'A');
    await tester.pump(studio.amp.timeout);
    await tester.pump(const Duration(seconds: 2));
    driver.emit([0xb0, 80, 127]);
    await tester.pump(const Duration(seconds: 10));
    expect(midi.retryProgress.value?.paused, isTrue);
    expect(midi.retryProgress.value?.secondsRemaining, 3);
    expect(driver.writes, hasLength(1));
    driver.onWrite = respond;
    driver.emit([0xb0, 80, 0]);
    await tester.pump(const Duration(seconds: 3));
    expect(midi.verifiedIdentity, isNotNull);
    expect(midi.retryProgress.value, isNull);
    expect(studio.amp.live, isFalse);
  });

  scenario('a reopened USB adapter and its missing amp share three attempts', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final midi = studio.midi;
    await midi.connect('A', 'A');
    await tester.pump();
    driver.opened.clear();
    driver.broken = 'A';
    driver.writes.clear();
    driver.onWrite = null;
    await midi.refresh();
    await tester.pump(const Duration(seconds: 5));
    expect(midi.retryProgress.value?.attempt, 2);
    driver.broken = null;
    await tester.pump(const Duration(seconds: 5));
    expect(midi.connected, isTrue);
    expect(midi.retryProgress.value?.running, isTrue);
    await tester.pump(studio.amp.timeout);
    expect(midi.retryProgress.value?.attempt, 3);
    expect(midi.retryProgress.value?.isPanel, isTrue);
    await tester.pump(const Duration(seconds: 7));
    expect(midi.retryProgress.value?.exhausted, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(
      driver.writes.map((m) => m.bytes),
      List.filled(2, GmSysex.requestEditBuffer()),
    );
  });

  scenario('setup changes during a retry cannot start a fourth panel check', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final midi = studio.midi;
    final respond = driver.onWrite!;
    driver.onWrite = null;
    await midi.connect('A', 'A');
    await tester.pump(studio.amp.timeout);
    // Invalidate every panel before identification can finish.
    driver.onWrite = (message) async {
      driver.setup.add(null);
      await respond(message);
    };
    for (var i = 1; i <= 3; i++) {
      expect(midi.retryProgress.value?.attempt, i);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(midi.retryProgress.value?.exhausted, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(driver.writes, hasLength(4));
    expect(studio.amp.live, isFalse);
  });

  scenario('a wrong identity during retry cancels all pending checks', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    final midi = studio.midi;
    final respond = driver.onWrite!;
    driver.onWrite = null;
    await midi.connect('A', 'A');
    await tester.pump(studio.amp.timeout);
    driver.onWrite = (message) async {
      if (GmIdentity.isRequest(message)) {
        driver.emit([..._StartingDriver._identity]..[8] = 0x7f);
      } else {
        await respond(message);
      }
    };
    await tester.pump(const Duration(seconds: 5));
    expect(midi.identityIssue, 'Unexpected model reply');
    expect(midi.retryProgress.value, isNull);
    await tester.pump(const Duration(minutes: 1));
    expect(driver.writes, hasLength(3));
    expect(midi.verifiedIdentity, isNull);
  });

  scenario('an unexpected second identity cannot trigger unattended retries', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.emit(_StartingDriver._identity);
    driver.writes.clear();
    await tester.pump(const Duration(seconds: 15));
    expect(driver.writes, isEmpty);
    expect(studio.midi.verifiedIdentity, isNull);
  });

  scenario('switching to APP does not prevent a silent amp from recovering', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.switchMemory();
    studio.edit(21, 45);
    driver.ignoreConfig = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 2));
    expect(studio.midi.allowsMute, isFalse);
    driver.ignoreConfig = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(studio.midi.verifiedIdentity, isNotNull);
    expect(studio.hardware, isFalse);
    expect(studio.app.values[21], 45);
  });

  scenario('firmware 1.16 effect levels alone retain the bypass mask', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    // The three masks and native readbacks came from a wired GM40. Exercise
    // the same session-only control followed by a full editor gesture.
    for (final (level, toggle, mask) in [
      (29, 54, 8),
      (28, 53, 4),
      (1, 52, 2),
    ]) {
      studio.edit(toggle, 0);
      await tester.pump();
      driver.writes.clear();
      studio.amp.edit(level, 1);
      await tester.pump();
      await studio.amp.requestConfig();
      expect(studio.amp.rawValues[level], 2);
      expect(studio.amp.config!.bytes[1], mask);
      expect(studio.amp.values[toggle], 0);
      studio.edit(level, 2);
      await tester.pump();
      await studio.amp.requestConfig();
      expect(studio.amp.rawValues[level], 4);
      expect(studio.amp.config!.bytes[1], 0);
      expect(studio.amp.values[toggle], 127);
      expect(driver.writes.map((w) => w.bytes).where((b) => b.first == 0xb0), [
        [0xb0, level, 1],
        [0xb0, level, 2],
        [0xb0, toggle, 127],
      ]);
    }
  });

  for (final (level, toggle, effect) in [
    (1, 52, 'Modulation'),
    (28, 53, 'Delay'),
    (29, 54, 'Reverb'),
  ]) {
    for (final bypassed in [false, true]) {
      scenario(
        'physical $effect sweep reconciles previous off against bypass=$bypassed',
        (tester, studio, driver) async {
          driver.interrupted = 0;
          await studio.midi.connect('A', 'A');
          await tester.pump();
          studio.enableLive();
          studio.edit(toggle, 0);
          await tester.pump();
          expect(studio.amp.values[toggle], 0);
          driver.writes.clear();
          // Model the knob reporting a level but no switch message.
          if (!bypassed) driver.model.exchange([0xb0, toggle, 127]);
          for (final value in [41, 42, 43]) {
            driver.emit(GmSysex.reportParameter(level, value));
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(driver.writes, isEmpty);
          await tester.pump(const Duration(milliseconds: 300));
          expect(driver.writes.single.bytes, GmSysex.requestConfig());
          expect(studio.amp.values[toggle], bypassed ? 0 : 127);
          expect(studio.amp.live, isTrue);
          expect(studio.amp.reading, isFalse);
        },
      );
    }
  }

  scenario('one status read reconciles a mixed sweep and retains newer input', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    driver.ignoreConfig = true;
    for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
      driver.emit([0xb0, toggle, 0]);
      driver.emit(GmSysex.reportParameter(level, 89));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(driver.writes.single.bytes, GmSysex.requestConfig());
    driver.emit(GmSysex.reportParameter(53, 0));
    driver.emit(GmSysex.reportConfig([0, 0, 0, 0]));
    await tester.pump();
    expect(studio.amp.values[52], 127);
    expect(studio.amp.values[53], 0);
    expect(studio.amp.values[54], 127);
    expect(
      studio.amp.effectIndicatorSource(53),
      EffectIndicatorSource.switchInput,
    );
    driver.emit(GmSysex.reportParameter(1, 0));
    driver.emit(GmSysex.reportParameter(28, 122));
    await studio.midi.disconnect();
    await tester.pump(const Duration(milliseconds: 300));
    expect(driver.writes, hasLength(1));
  });

  scenario('newer Reverb switch takes priority over delayed status', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    driver.onWrite = null;
    driver.emit([0xb0, 54, 0]);
    driver.emit(GmSysex.reportParameter(29, 89));
    await tester.pump(const Duration(milliseconds: 300));
    expect(driver.writes.single.bytes, GmSysex.requestConfig());
    driver.emit([0xb0, 54, 127]);
    driver.emit(GmSysex.reportConfig([0, 8, 0, 0]));
    await tester.pump();
    expect(studio.amp.values[54], 127);
    driver.emit(GmSysex.reportParameter(29, 0));
    await studio.midi.disconnect();
    await tester.pump(const Duration(milliseconds: 300));
    expect(driver.writes, hasLength(1));
  });

  scenario(
    'missing startup settings allow a manual retry without enabling Live',
    (tester, studio, driver) async {
      driver.interrupted = 0;
      driver.ignoreConfig = true;
      await studio.midi.connect('A', 'A');
      await tester.pump();
      expect(studio.amp.readingSettings, isTrue);
      await tester.pump(const Duration(seconds: 9));
      expect(studio.amp.readingSettings, isFalse);
      expect(studio.amp.config, isNull);
      expect(studio.amp.panelCurrent, isTrue);
      expect(driver.writes, hasLength(3));
      driver.ignoreConfig = false;
      await studio.amp.requestConfig();
      expect(studio.amp.config, isNotNull);
      expect(studio.amp.live, isFalse);
      expect(driver.writes, hasLength(4));
    },
  );

  scenario('one startup recheck after a CoreMIDI setup event', (
    tester,
    studio,
    driver,
  ) async {
    final midi = studio.midi;
    await midi.connect('A', 'A');
    await tester.pump();
    expect(studio.amp.panelCurrent, isTrue);
    expect(midi.verifiedIdentity, isNull);
    await tester.pump(const Duration(milliseconds: 260));
    expect(midi.verifiedIdentity?.firmware, '1.16');
    expect(studio.amp.live, isFalse);
    expect(driver.writes.map((w) => w.bytes), [
      GmSysex.requestEditBuffer(),
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
    expect(studio.amp.config, isNotNull);
    studio.enableLive();
    driver.setup.add(null);
    expect(studio.amp.live, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(midi.verifiedIdentity?.firmware, '1.16');
    expect(driver.writes.skip(4).map((w) => w.bytes), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
    ]);
    expect(studio.amp.live, isFalse);
  });

  scenario('setup bursts probe once and never overwrite a monitor draft', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    driver.writes.clear();
    driver.setup.add(null);
    driver.setup.add(null);
    await tester.pump(const Duration(milliseconds: 300));
    expect(driver.writes.map((m) => m.bytes), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
    ]);
    studio.edit(29, 71);
    driver.setup.add(null);
    await tester.pump(const Duration(seconds: 1));
    expect(studio.amp.values[29], 71);
    expect(studio.midi.verifiedIdentity, isNotNull);
    expect(studio.amp.recoveredDraft, isTrue);
    expect(studio.midi.allowsLive, isFalse);
    expect(driver.writes, hasLength(4));
  });

  scenario('startup never retries a second interruption', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 2;
    await studio.midi.connect('A', 'A');
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pump(const Duration(seconds: 4));
    expect(driver.panels, 2);
    expect(studio.midi.allowsLive, isFalse);
    expect(driver.writes, hasLength(2));
  });

  scenario('a local AMP edit survives the pending startup refresh', (
    tester,
    studio,
    driver,
  ) async {
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.edit(29, 71);
    await tester.pump(const Duration(seconds: 1));
    expect(studio.amp.values[29], 71);
    expect(driver.writes, hasLength(4));
    expect(studio.midi.verifiedIdentity, isNotNull);
    expect(studio.amp.recoveredDraft, isTrue);
  });

  scenario('a disconnect cancels the pending startup refresh', (
    tester,
    studio,
    driver,
  ) async {
    await studio.midi.connect('A', 'A');
    await studio.midi.disconnect();
    await tester.pump(const Duration(seconds: 2));
    expect(studio.hardware, isFalse);
    expect(driver.writes, hasLength(1));
  });

  scenario('a silent identity inquiry never replays or enables output', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    driver.answer = false;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    driver.emit(_StartingDriver._identity);
    await tester.pump();
    expect(driver.writes, hasLength(2));
    expect(studio.midi.verifiedIdentity, isNull);
    expect(studio.enableLive, throwsStateError);
  });

  scenario('a confirmed audition uses only Live and ends in monitor mode', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    await studio.amp.requestConfig();
    studio.enableLive();
    driver.writes.clear();
    await studio.amp.audition({...studio.app.values, 29: 34, 30: 124});
    await tester.pump();
    final events = driver.writes.map((w) => w.bytes).toList();
    final controls = events.where((bytes) => bytes.first == 176);
    expect(controls.map((bytes) => bytes[1]), [
      31,
      57,
      56,
      64,
      21,
      22,
      23,
      24,
      25,
      12,
      26,
      1,
      4,
      27,
      28,
      29,
      52,
      53,
      54,
      55,
      63,
    ]);
    expect(events.skip(21), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
    ]);
    expect(studio.amp.live, isFalse);
    expect(studio.amp.values[29], 34);
    expect(studio.midi.verifiedIdentity?.firmware, '1.16');
  });

  scenario('an audition owns Live until the readback finishes', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    final hold = Completer<void>();
    final respond = driver.onWrite!;
    driver.onWrite = (bytes) async {
      if (bytes.first == 0xb0 && bytes[1] == 31) await hold.future;
      await respond(bytes);
    };
    final attempt = studio.amp.audition({...studio.app.values, 29: 34});
    await tester.pump();
    expect(studio.amp.auditioning, isTrue);
    expect(studio.amp.canSendLive(29), isFalse);
    expect(() => studio.edit(29, 85), throwsStateError);
    expect(driver.writes.where((m) => m.bytes.first == 0xb0), hasLength(1));
    hold.complete();
    await attempt;
    await tester.pump();
    expect(studio.amp.auditioning, isFalse);
    expect(studio.amp.values[29], 34);
    expect(studio.amp.live, isFalse);
  });

  scenario('Live cannot carry over from APP or opening a library', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    studio.switchMemory();
    expect(studio.amp.live, isFalse);
    studio.enableLive();
    studio.switchMemory();
    expect(studio.amp.live, isFalse);
    studio.enableLive();
    studio.openLibrary();
    expect(studio.amp.live, isFalse);
    studio.switchMemory();
    studio.edit(29, 66);
    await tester.pump();
    expect(driver.writes, hasLength(3));
  });

  scenario('a stored record alone cannot select a sounding tone', (
    tester,
    studio,
    driver,
  ) async {
    driver.interrupted = 0;
    await studio.midi.connect('A', 'A');
    await tester.pump();
    studio.enableLive();
    final original = studio.amp.rawValues;
    final stored = GmPreset.fromValues({...original, 29: 99});
    driver.emit(GmSysex.reportPreset(17, stored));
    await tester.pump();
    expect(studio.amp.live, isFalse);
    expect(studio.amp.rawValues, original);
    expect(studio.amp.slotKnown, isFalse);
    expect(studio.amp.panelCurrent, isFalse);
    expect(studio.amp.hasStoreSource, isFalse);
    expect(studio.enableLive, throwsStateError);
    expect(driver.writes, hasLength(3));
  });
}
