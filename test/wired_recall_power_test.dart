@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'support/fake_midi_driver.dart';

/// A synthetic duplex CoreMIDI-compatible endpoint. It uses the production
/// transport policy, never a rehearsal grant or any native MIDI plugin.
final class _Peer extends FakeMidiDriver {
  _Peer() {
    onWrite = _respond;
  }

  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Wired test interface',
      canReceive: true,
      canSend: true,
      wired: true,
      connected: opened.contains('A'),
    ),
  ];

  static final identity = [
    0xf0,
    0x7e,
    0,
    6,
    2,
    0,
    0x20,
    0x44,
    16,
    0,
    9,
    0,
    ...'1.16'.codeUnits,
    0xf7,
  ];

  int slot = 53;
  (int, int)? globalEq;
  (int, int)? recalledEq;
  int ordinal = 3;
  List<int> setupBytes = [16, 0, 36, 1];
  int configReads = 0;
  int panelReads = 0;
  int? dropConfig;
  int? dropPanel;
  int? wrongSlot;
  int? interruptPanel;
  bool echoProgram = false;
  bool ignoreSoak = false;
  int? powerReport;
  bool changeReservedByte = false;
  bool disconnectSpeaker = false;

  void emit(List<int> bytes) => sources.add((id: 'A', bytes: bytes));
  List<List<int>> get traffic => [for (final event in writes) event.bytes];

  void resetCounts() {
    configReads = 0;
    panelReads = 0;
    writes.clear();
  }

  void _respond(List<int> message) {
    if (GmIdentity.isRequest(message)) {
      emit(identity);
    } else if (listEquals(message, GmSysex.requestConfig())) {
      if (++configReads != dropConfig) emit(GmSysex.reportConfig(setupBytes));
    } else if (listEquals(message, GmSysex.requestEditBuffer())) {
      panelReads++;
      if (panelReads == dropPanel) return;
      if (panelReads == interruptPanel) setup.add(null);
      final record = List.filled(32, 0);
      record[1] = slot;
      if (changeReservedByte && panelReads == 2) record[26] = 1;
      if (disconnectSpeaker) setupBytes = [16, 0, 36, 0];
      record[31] = ordinal << 4;
      var preset = GmPreset.fromBytes(record);
      // Add only the two EQ fields to the generated test tone.
      if (globalEq case (final resonance, final presence)) {
        preset = GmPreset.fromValues({
          ...preset.values,
          24: resonance,
          25: presence,
        }, base: preset);
      }
      emit(
        GmSysex.reportPreset(
          panelReads == wrongSlot ? slot ^ 1 : slot,
          preset,
          editBuffer: true,
        ),
      );
    } else if (message.length == 2 && message.first == 0xc0) {
      slot = message.last;
      if (echoProgram) emit(message);
      if (recalledEq != null) {
        // A stored record may follow the PC echo. Its local settings differ
        // from the global settings in the subsequent live panel replies.
        final stored = List.filled(32, 0)
          ..[11] = 36
          ..[13] = 41;
        emit(GmSysex.reportPreset(slot, GmPreset.fromBytes(stored)));
        globalEq = recalledEq;
      }
    } else if (message.length == 3 && message[0] == 0xb0 && message[1] == 30) {
      if (powerReport case final value?) {
        emit(message);
        emit(GmSysex.reportParameter(30, value));
      }
      if (ignoreSoak) return;
      ordinal = switch (message.last) {
        < 26 => 0,
        < 52 => 1,
        < 78 => 2,
        < 102 => 3,
        _ => 4,
      };
    } else {
      fail('Unexpected MIDI output: $message');
    }
  }
}

void main() {
  late WidgetTester clock;
  late Workstation studio;
  late _Peer peer;

  void scenario(
    String name,
    Future<void> Function() body, {
    bool plugged = true,
    (int, int)? initialEq,
    (int, int)? recalledEq,
  }) {
    testWidgets(name, (tester) async {
      clock = tester;
      final root = Directory.systemTemp.createTempSync('wired-recall-power-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      peer = _Peer();
      if (initialEq != null) {
        peer.slot = 93;
        peer.globalEq = initialEq;
        peer.recalledEq = recalledEq;
      }
      if (!plugged) peer.setupBytes[3] = 0;
      final midi = MidiTransport(driver: peer);
      studio = Workstation(catalog, midi, root: root);
      try {
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pump();
        expect(midi.verifiedIdentity?.firmware, '1.16');
        expect(studio.amp.panelCurrent, isTrue);
        expect(studio.amp.config?.bytes, peer.setupBytes);
        peer.resetCounts();
        await body();
      } finally {
        studio.dispose();
        catalog.dispose();
        await peer.setup.close();
        await peer.sources.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  Future<void> execute(PhysicalOperation operation) async {
    final permit = studio.midi.prepareWrite([operation.message]).authorize();
    try {
      await operation.execute(permit.send, isCurrent: () => permit.active);
    } finally {
      permit.close();
    }
  }

  // Let any settling intervals, read deadlines and missing-reply cases run
  // on the widget clock. A failure must never cause another physical write.
  Future<void> confirm(
    PhysicalOperation operation, {
    bool reject = false,
  }) async {
    var done = false;
    final result = expectLater(
      execute(operation),
      reject ? throwsStateError : completes,
    ).whenComplete(() => done = true);
    await clock.pump();
    for (var i = 0; !done && i < 120; i++) {
      await clock.pump(const Duration(milliseconds: 100));
    }
    expect(
      done,
      isTrue,
      reason: 'Operation did not settle within 12 fake seconds',
    );
    await result;
    expect(studio.amp.busy, isFalse);
  }

  PhysicalOperation recall(int slot) =>
      studio.amp.prepareRecall(slot, verifyPanel: true);
  PhysicalOperation soak(int raw) =>
      studio.amp.prepareSoak(raw, verifyPanel: true);

  final config = GmSysex.requestConfig();
  final panel = GmSysex.requestEditBuffer();

  scenario(
    'a global Soak toggle cannot confirm with a lost speaker flag',
    () async {
      peer.onWrite = (message) {
        if (message.length == 16 && message[9] == 0x50) {
          peer.setupBytes = [16, 0, 4, 0];
          return;
        }
        peer._respond(message);
      };
      await confirm(
        studio.amp.prepareSettings(globalSoak: false),
        reject: true,
      );
      expect(studio.amp.panelCurrent, isFalse);
      expect(studio.midi.allowsPower, isFalse);
    },
  );

  scenario(
    'confirmed routing forgets old pedal and partial delay input',
    () async {
      final amp = studio.amp;
      amp.omni = true;
      peer.emit([0xb0, 7, 87]);
      peer.emit([0xb1, 4, 40]);
      await clock.pump();
      expect(amp.pedalInput(7), 87);
      peer.onWrite = (message) {
        if (message.length == 16 && message[9] == 0x50) {
          peer.setupBytes = [1, 0, 36, 1];
          return;
        }
        peer._respond(message);
      };
      await confirm(amp.prepareSettings(midiChannel: 2, omni: false));
      expect(amp.pedalInput(7), isNull);
      final previous = amp.rawValues[4]!;
      peer.emit([0xb1, 36, previous.isOdd ? 0 : 127]);
      await clock.pump();
      expect(amp.rawValues[4], previous);
    },
  );

  scenario(
    'interrupted unmute cannot retain the old positive mute report',
    () async {
      peer.setupBytes = [16, 1, 36, 1];
      await studio.amp.requestConfig();
      expect(studio.amp.reportedMute, isTrue);
      peer.onWrite = (message) {
        if (listEquals(message, [0xb0, 9, 0])) {
          peer.setupBytes = [16, 0, 36, 1];
          peer.emit([0xb0, 4, 79]);
          return;
        }
        peer._respond(message);
      };
      await confirm(studio.amp.prepareMute(false), reject: true);
      expect(studio.amp.reportedMute, isNull);
      expect(studio.amp.values[9], 0);
    },
  );

  for (final lateProgram in [
    [0xc0, 127],
    [0xb0, 16, 127],
    GmSysex.reportParameter(16, 127),
    GmSysex.reportPreset(127, GmPreset.fromBytes(List.filled(32, 0))),
  ]) {
    scenario(
      'a matching late recall invalidates both panels: $lateProgram',
      () async {
        peer.onWrite = (message) {
          if (listEquals(message, config) && peer.panelReads == 2) {
            peer.ordinal = 4;
            peer.emit(lateProgram);
          }
          peer._respond(message);
        };
        await confirm(recall(127), reject: true);
        expect(peer.panelReads, 2);
        expect(studio.amp.panelCurrent, isFalse);
        expect(studio.midi.verifiedIdentity, isNull);
        expect(peer.traffic.where((m) => m.first == 0xc0), hasLength(1));
      },
    );
  }

  for (final slot in [0, 127]) {
    scenario(
      'PC $slot requires two matching requested panel reports without echo',
      () async {
        expect(studio.midi.allowsRecall, isTrue);
        await confirm(recall(slot));
        expect(peer.traffic, [
          config,
          [0xc0, slot],
          panel,
          panel,
          config,
        ]);
        expect(studio.amp.slotKnown, isTrue);
        expect(studio.amp.slot, slot);
        expect(studio.amp.rawValues[56], slot);
        expect(studio.amp.panelCurrent, isTrue);
        expect(studio.amp.rawValues[30], 93);
      },
    );
  }

  for (final (initial, reported) in [
    ((100, 215), (99, 214)),
    ((100, 215), (99, 215)),
    ((103, 212), (103, 212)),
  ]) {
    scenario(
      'recall uses the live global EQ $initial → $reported without correction',
      () async {
        final amp = studio.amp;
        expect(amp.config?.globalEq, isTrue);
        expect((amp.rawValues[24], amp.rawValues[25]), initial);
        expect(
          () => amp.keepLocalSettings(amp.rawValues, eq: true, soak: true),
          throwsStateError,
        );
        expect(peer.traffic, isEmpty);
        peer.echoProgram = true;
        final seen = <(int?, int?)>{};
        amp.addListener(() => seen.add((amp.rawValues[24], amp.rawValues[25])));

        for (final slot in [0, 93]) {
          peer.resetCounts();
          await confirm(recall(slot));
          expect(peer.traffic, [
            config,
            [0xc0, slot],
            panel,
            panel,
            config,
          ]);
          expect(amp.slotKnown, isTrue);
          expect(amp.slot, slot);
          expect(amp.config?.globalEq, isTrue);
          expect((amp.rawValues[24], amp.rawValues[25]), reported);
          expect(
            (amp.values[24], amp.values[25]),
            (reported.$1 >> 1, reported.$2 >> 1),
          );
          expect(amp.rawValues[30], 93);
        }
        expect(seen, everyElement(isIn([initial, reported])));
      },
      initialEq: initial,
      recalledEq: reported,
    );
  }

  void externalRecall(int slot) {
    peer.slot = slot;
    peer.globalEq = (99, 215);
    peer.emit([0xc0, slot]);
    peer.emit(
      GmSysex.reportPreset(
        slot,
        GmPreset.fromBytes(
          List.filled(32, 0)
            ..[11] = 36
            ..[13] = 41,
        ),
      ),
    );
  }

  scenario(
    'external recall waits for the live EQ, never adopting the stored EQ',
    () async {
      studio.enableLive();
      externalRecall(0);
      final amp = studio.amp;
      expect(amp.live, isFalse);
      expect(amp.hasStoreSource, isFalse);
      expect(amp.panelCurrent, isFalse);
      expect(amp.config, isNull);
      expect((amp.rawValues[24], amp.rawValues[25]), (100, 215));
      await clock.pump(const Duration(milliseconds: 100));
      externalRecall(93);
      await clock.pump(const Duration(milliseconds: 150));
      expect(peer.traffic, isEmpty);
      await clock.pump(const Duration(milliseconds: 100));
      expect(peer.traffic, [panel, GmIdentity.request(), config]);
      expect(amp.panelCurrent, isTrue);
      expect(amp.slot, 93);
      expect((amp.rawValues[24], amp.rawValues[25]), (99, 215));
      expect(amp.rawValues[30], 93);
      expect(amp.config?.globalEq, isTrue);
      expect(amp.live, isFalse);
      expect(studio.midi.verifiedIdentity?.firmware, '1.16');
    },
    initialEq: (100, 215),
  );

  scenario(
    'a mismatched external recall reply cannot re-enable Live',
    () async {
      peer.wrongSlot = 1;
      externalRecall(0);
      await clock.pump(const Duration(milliseconds: 300));
      expect(peer.traffic, [panel]);
      expect(studio.midi.verifiedIdentity, isNull);
      expect(studio.amp.hasStoreSource, isFalse);
      expect(studio.enableLive, throwsStateError);
    },
  );

  scenario('a pending local draft survives an external recall', () async {
    studio.edit(24, 77);
    final draft = studio.amp.rawValues;
    externalRecall(0);
    await clock.pump(const Duration(milliseconds: 300));
    expect(peer.traffic, isEmpty);
    expect(studio.amp.hasLocalDraft, isTrue);
    expect(studio.amp.rawValues, draft);
    expect(studio.amp.panelCurrent, isFalse);
    expect(studio.amp.live, isFalse);
    await studio.amp.refresh();
    expect(studio.amp.rawValues[24], 99);
    expect(studio.amp.hasLocalDraft, isFalse);
  });

  for (final reason in ['edit', 'STORE', 'disconnect', 'ambiguous identity']) {
    scenario('pending external recall read respects $reason', () async {
      if (reason == 'ambiguous identity') peer.emit(_Peer.identity);
      externalRecall(0);
      switch (reason) {
        case 'edit':
          studio.edit(24, 77);
        case 'STORE':
          peer.emit([0xb0, 80, 127]);
          peer.emit([0xb0, 80, 0]);
        case 'disconnect':
          await studio.midi.disconnect();
      }
      await clock.pump(const Duration(milliseconds: 300));
      expect(peer.traffic, isEmpty);
      expect(studio.amp.live, isFalse);
      if (reason == 'edit') expect(studio.amp.values[24], 77);
    });
  }

  scenario(
    'five CC30 sectors use canonical values and preserve a known slot',
    () async {
      await confirm(recall(127));
      for (final raw in [0, 31, 62, 93, 124]) {
        peer.resetCounts();
        expect(studio.midi.allowsPower, isTrue);
        expect(studio.midi.allowsSpeakerOff, isTrue);
        await confirm(soak(raw));
        expect(peer.traffic, [
          config,
          [0xb0, 30, raw],
          panel,
          config,
        ]);
        expect(studio.amp.rawValues[30], raw);
        expect(studio.amp.slotKnown, isTrue);
        expect(studio.amp.slot, 127);
        expect(studio.amp.panelCurrent, isTrue);
      }
    },
  );

  scenario('CC30 preserves unsent monitor edits and explicit bypass', () async {
    studio.edit(56, 85);
    studio.edit(29, 74);
    studio.edit(54, 0);
    final draft = studio.amp.rawValues;
    final controls = studio.amp.values;
    expect(studio.amp.hasLocalDraft, isTrue);
    expect(peer.traffic, isEmpty);

    await confirm(soak(62));
    expect(peer.traffic, [
      config,
      [0xb0, 30, 62],
      panel,
      config,
    ]);
    expect(studio.amp.rawValues, {...draft, 30: 62});
    expect(studio.amp.values, {...controls, 30: 62});
    expect(studio.amp.hasLocalDraft, isTrue);
    expect(studio.amp.live, isFalse);
    expect(studio.amp.slotKnown, isFalse);
  });

  scenario(
    'a matching PC echo does not replace either requested panel',
    () async {
      peer.echoProgram = true;
      await confirm(recall(64));
      expect(peer.traffic, [
        config,
        [0xc0, 64],
        panel,
        panel,
        config,
      ]);
      expect(studio.amp.slotKnown, isTrue);
      expect(studio.amp.slot, 64);
      expect(studio.amp.rawValues[56], 64);
      expect(studio.amp.panelCurrent, isTrue);
    },
  );

  scenario(
    'matching sector SysEx feedback still requires a solicited panel',
    () async {
      peer.powerReport = 95;
      await confirm(soak(93));
      expect(peer.panelReads, 1);
      expect(peer.configReads, 2);
      expect(studio.amp.rawValues[30], 93);
    },
  );

  for (final value in [62, 128]) {
    scenario(
      'out-of-sector Power Soak report $value revokes verification',
      () async {
        peer.powerReport = value;
        await confirm(soak(93), reject: true);
        expect(studio.amp.panelCurrent, isFalse);
        expect(studio.midi.verifiedIdentity, isNull);
      },
    );
  }

  scenario('an absent plug permits only Speaker Off', () async {
    expect(studio.midi.allowsPower, isFalse);
    expect(studio.midi.allowsRecall, isFalse);
    expect(() => recall(1), throwsStateError);
    expect(() => soak(31), throwsStateError);
    expect(studio.midi.allowsSpeakerOff, isTrue);
    for (final command in [
      [0xc0, 1],
      [0xb0, 30, 31],
    ]) {
      expect(() => studio.midi.prepareWrite([command]), throwsStateError);
    }
    expect(peer.traffic, isEmpty);
    await confirm(soak(0));
    expect(peer.traffic, [
      config,
      [0xb0, 30, 0],
      panel,
      config,
    ]);
    expect(studio.amp.rawValues[30], 0);
    expect(studio.amp.slotKnown, isFalse);
  }, plugged: false);

  for (final pc in [true, false]) {
    final action = pc ? 'recall' : 'power';
    scenario(
      '$action cancels on configuration drift before dispatch',
      () async {
        final operation = pc ? recall(1) : soak(62);
        peer.setupBytes = [16, 0, 4, 1];
        await confirm(operation, reject: true);
        expect(peer.traffic, [config]);
      },
    );
    scenario(
      '$action fails when the plug clears on the final status',
      () async {
        peer.disconnectSpeaker = true;
        await confirm(pc ? recall(1) : soak(62), reject: true);
        expect(peer.configReads, 2);
        expect(studio.amp.panelCurrent, isFalse);
        expect(studio.midi.allowsPower, isFalse);
        expect(studio.midi.allowsRecall, isFalse);
      },
    );
    scenario('$action never writes after a missing setup response', () async {
      peer.dropConfig = 1;
      await confirm(pc ? recall(1) : soak(62), reject: true);
      expect(peer.traffic, [config]);
    });
    scenario(
      '$action cannot succeed with a missing final configuration',
      () async {
        peer.dropConfig = 2;
        await confirm(pc ? recall(1) : soak(62), reject: true);
        expect(peer.traffic, [
          config,
          if (pc) [0xc0, 1] else [0xb0, 30, 62],
          panel,
          if (pc) panel,
          config,
        ]);
        expect(studio.amp.panelCurrent, isFalse);
      },
    );
    scenario(
      '$action rejects a valid panel after a topology interruption',
      () async {
        peer.interruptPanel = 1;
        await confirm(pc ? recall(1) : soak(62), reject: true);
        expect(peer.traffic, [
          config,
          if (pc) [0xc0, 1] else [0xb0, 30, 62],
          panel,
        ]);
        expect(studio.amp.panelCurrent, isFalse);
      },
    );
  }

  scenario('a forwarded PC echo alone does not establish a program', () async {
    peer.echoProgram = true;
    peer.dropPanel = 1;
    await confirm(recall(127), reject: true);
    expect(peer.traffic.where((m) => m.first == 0xc0), [
      [0xc0, 127],
    ]);
    expect(studio.amp.slotKnown, isFalse);
    expect(studio.amp.panelCurrent, isFalse);
  });

  for (final report in [1, 2]) {
    scenario('PC refuses wrong slot on requested report $report', () async {
      peer.wrongSlot = report;
      await confirm(recall(0), reject: true);
      expect(peer.panelReads, greaterThanOrEqualTo(report));
      expect(studio.amp.slotKnown, isFalse);
      expect(studio.amp.panelCurrent, isFalse);
    });
  }

  scenario(
    'PC rejects disagreement in an opaque byte at the same address',
    () async {
      peer.changeReservedByte = true;
      await confirm(recall(127), reject: true);
      expect(peer.panelReads, 2);
      expect(studio.amp.slotKnown, isFalse);
      expect(studio.amp.panelCurrent, isFalse);
    },
  );

  scenario(
    'power with no requested panel response remains unverified',
    () async {
      peer.dropPanel = 1;
      await confirm(soak(31), reject: true);
      expect(peer.traffic, [
        config,
        [0xb0, 30, 31],
        panel,
      ]);
      expect(studio.amp.panelCurrent, isFalse);
    },
  );

  for (final known in [true, false]) {
    scenario(
      'matching power at a different panel address fails (known=$known)',
      () async {
        if (known) await confirm(recall(127));
        peer.resetCounts();
        peer.wrongSlot = 1;
        await confirm(soak(31), reject: true);
        expect(peer.traffic, [
          config,
          [0xb0, 30, 31],
          panel,
        ]);
        expect(studio.amp.slotKnown, isFalse);
        expect(studio.amp.panelCurrent, isFalse);
        expect(studio.midi.verifiedIdentity, isNull);
      },
    );
  }

  scenario('unchanged power readback cannot confirm a new sector', () async {
    peer.ignoreSoak = true;
    await confirm(soak(31), reject: true);
    expect(peer.traffic, [
      config,
      [0xb0, 30, 31],
      panel,
    ]);
    expect(studio.amp.panelCurrent, isFalse);
  });
}
