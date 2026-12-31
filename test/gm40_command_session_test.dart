import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/live_controllers.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'support/fake_midi_driver.dart';

// An independent inventory. A new controller must be explicitly classified
// before a changed production allowlist can pass this suite.
const _live = {
  1,
  4,
  12,
  21,
  22,
  23,
  24,
  25,
  26,
  27,
  28,
  29,
  31,
  52,
  53,
  54,
  55,
  56,
  57,
  63,
  64,
};
const _guarded = {7, 9, 20, 30};

/// Real session, transport and write permits. The only endpoint is a fake
/// driver. The simulator handles tones and slot reports. This fixture models
/// the proposed long configuration fields separately because SimulatedAmp
/// has no persistent global settings or independent pedal verification.
class _Route {
  final driver = FakeMidiDriver();
  final model = SimulatedAmp();
  final amp = AmpSession();
  late final MidiTransport midi;
  late StreamSubscription<List<int>> input;
  final config = [15, 6, 1, 7];
  bool ignoreChanges = false;

  List<List<int>> get sent => [for (final event in driver.writes) event.bytes];

  Future<void> open({required bool rehearsal}) async {
    midi = rehearsal
        ? MidiTransport.rehearsal(driver: driver)
        : MidiTransport(driver: driver);
    input = midi.messages.listen(amp.receive);
    driver.onWrite = respond;
    await midi.refresh();
    await midi.connect('A', 'A');
    amp.connect(midi.send);
    await amp.refresh();
    expect(amp.panelCurrent, isTrue);
    expect(sent, [GmSysex.requestEditBuffer()]);
    driver.writes.clear();
  }

  MidiLivePermit enableLive() {
    expect(amp.panelCurrent, isTrue);
    final permit = midi.beginLive(
      channel: amp.channel,
      onRevoked: amp.disableLive,
    );
    addTearDown(permit.close);
    amp.enableLive(
      permit.send,
      onClose: permit.close,
      controllers: permit.controllers,
    );
    expect(amp.live && permit.active, isTrue);
    return permit;
  }

  Future<void> close() async {
    await input.cancel();
    midi.dispose();
    amp.dispose();
    await driver.sources.close();
    await driver.setup.close();
  }

  void reply(List<int> bytes) => driver.sources.add((id: 'A', bytes: bytes));

  void respond(List<int> bytes) {
    if (GmSysex.isReadRequest(bytes)) {
      reply(
        GmSysex.decode(bytes).command == 0x10
            ? GmSysex.reportConfig(config)
            : model.exchange(bytes),
      );
      return;
    }
    if (ignoreChanges) return;
    if (bytes.first == 0xf0) {
      final command = GmSysex.decode(bytes);
      expect(command.command, 0x50);
      expect(command.fromAmp, isFalse);
      config.setRange(0, 3, command.payload);
      return;
    }
    if (bytes.length == 3) {
      if (bytes[1] == 7 || bytes[1] == 20) return;
      if (bytes[1] == 9) {
        config[1] = bytes.last == 127 ? config[1] | 1 : config[1] & ~1;
        return;
      }
    }
    reply(model.exchange(bytes));
  }

  Future<void> confirm(PhysicalOperation command) async {
    final permit = midi.prepareWrite([command.message]).authorize();
    try {
      await command.execute(permit.send, isCurrent: () => permit.active);
    } finally {
      permit.close();
    }
  }
}

void main() {
  late _Route route;
  late AmpSession amp;
  Future<void> connect({bool rehearsal = false}) async {
    route = _Route();
    amp = route.amp;
    await route.open(rehearsal: rehearsal);
  }

  tearDown(() => route.close());

  test('all 25 controls are local in monitor mode, including pedals', () async {
    await connect();
    expect(byCc.keys.toSet(), {..._live, ..._guarded});
    expect(liveControllers, _live);
    for (final id in byCc.keys) {
      amp.edit(id, 127);
      amp.edit(id, 0);
    }
    await Future<void>.delayed(Duration.zero);
    expect(route.sent, isEmpty);
    expect(amp.live, isFalse);
  });

  test(
    'every seven-bit Live input traverses the fake duplex route once',
    () async {
      await connect(rehearsal: true);
      final original = route.model.exchange(GmSysex.requestBank());
      amp.channel = 16;
      route.enableLive();
      for (final cc in _live) {
        for (var value = 0; value < 128; value++) {
          final expected = cc == 12
              ? (value & 96) | (amp.values[26]! >> 2)
              : value;
          final count = route.driver.writes.length;
          amp.edit(cc, value);
          // Allow the serialized Live queue and synthetic feedback to drain.
          await Future<void>.delayed(Duration.zero);
          final reason = 'CC $cc at $value';
          expect(route.driver.writes.length, count + 1, reason: reason);
          expect(route.driver.writes.last.id, 'A', reason: reason);
          expect(route.driver.writes.last.bytes, [
            0xbf,
            cc,
            expected,
          ], reason: reason);
          final received = amp.values[cc]!;
          switch (cc) {
            case 12 || 31:
              expect(received >> 5, value >> 5, reason: reason);
            case 26:
              expect(amp.rawValues[12]! & 63, value >> 1, reason: reason);
            case 52 || 53 || 54 || 55 || 63 || 64:
              expect(received >= 64, value >= 64, reason: reason);
            default:
              expect(received, value, reason: reason);
          }
        }
        await Future<void>.delayed(Duration.zero);
        expect(amp.error, isNull);
        expect(amp.live, isTrue);
        final panel = route.model.exchange(GmSysex.requestEditBuffer());
        expect(amp.rawValues, GmSysex.decode(panel).preset.values);
      }
      expect(route.midi.counts.value.sent, 1 + _live.length * 128);
      expect(route.model.exchange(GmSysex.requestBank()), original);
    },
  );

  test('no unlisted CC leaks through Live or the ordinary send path', () async {
    await connect(rehearsal: true);
    var permit = route.enableLive();
    await expectLater(route.midi.sendControl([0xb0, 56, 88]), throwsStateError);
    for (var cc = 0; cc < 128; cc++) {
      final bytes = [0xb0, cc, 127];
      await expectLater(route.midi.send(bytes), throwsStateError);
      if (_live.contains(cc)) continue;
      if (_guarded.contains(cc)) {
        amp.edit(cc, 127);
      } else {
        expect(() => amp.edit(cc, 127), throwsArgumentError);
      }
      await expectLater(permit.send(bytes), throwsStateError);
      expect(permit.active || amp.live, isFalse);
      permit = route.enableLive();
    }
    for (final bytes in [
      [0xc0, 0],
      [0xb0, 56, 128],
      [0xb0, 56, 1, 80, 127],
      GmSysex.writeParameter(29, 1),
    ]) {
      await expectLater(permit.send(bytes), throwsStateError);
      expect(permit.active || amp.live, isFalse);
      permit = route.enableLive();
    }
    expect(route.sent, isEmpty);
  });

  test('recall verifies each of 128 slots across all 16 channels', () async {
    await connect(rehearsal: true);
    final original = route.model.exchange(GmSysex.requestBank());
    final bank = GmSysex.decode(original).bank;
    for (var channel = 1; channel <= 16; channel++) {
      amp.channel = channel;
      for (var slot = 0; slot < 128; slot++) {
        final recall = amp.prepareRecall(slot);
        expect(recall.hasReadback, isTrue);
        expect(route.driver.writes, hasLength(slot));
        await route.confirm(recall);
        expect(route.driver.writes.last.bytes, [0xc0 + channel - 1, slot]);
        expect(amp.slot, slot);
        expect(amp.slotKnown && amp.panelCurrent, isTrue);
        expect(amp.rawValues, bank[slot].values);
      }
      expect(route.driver.writes, hasLength(128));
      route.driver.writes.clear();
    }
    expect(route.model.exchange(GmSysex.requestBank()), original);
  });

  test(
    'pedal positions require single-use delivery and never imply feedback',
    () async {
      await connect(rehearsal: true);
      final original = amp.rawValues;
      for (final cc in [7, 20]) {
        for (var value = 0; value < 128; value++) {
          final action = amp.preparePedal(cc, value);
          expect(action.hasReadback, isFalse);
          await route.confirm(action);
          expect(route.driver.writes.last.bytes, [0xb0, cc, value]);
          expect(amp.pedalInput(cc), isNull);
        }
      }
      expect(route.driver.writes, hasLength(256));
      expect(amp.rawValues, original);
      expect(() => amp.preparePedal(56, 1), throwsArgumentError);
      expect(() => amp.preparePedal(7, 128), throwsRangeError);
    },
  );

  test(
    'every soak step and both mute states require distinct readbacks',
    () async {
      await connect(rehearsal: true);
      route.enableLive();
      for (final step in [124, 93, 62, 31, 0]) {
        await route.confirm(amp.prepareSoak(step));
        expect(route.sent, [
          [0xb0, 30, step],
          GmSysex.requestEditBuffer(),
        ]);
        expect(amp.rawValues[30], step);
        expect(amp.live, isFalse);
        route.driver.writes.clear();
      }
      await amp.requestConfig();
      route.driver.writes.clear();
      for (final value in [127, 0]) {
        await route.confirm(amp.prepareMute(value != 0));
        expect(route.sent, [
          GmSysex.requestConfig(),
          [0xb0, 9, value],
          GmSysex.requestConfig(),
        ]);
        expect(amp.values[9], value);
        expect(amp.config!.globalMute, value != 0);
        expect(amp.rawValues[30], 0);
        route.driver.writes.clear();
      }
      for (var raw = 0; raw < 128; raw++) {
        if (const {0, 31, 62, 93, 124}.contains(raw)) continue;
        expect(() => amp.prepareSoak(raw), throwsArgumentError);
      }
    },
  );

  test(
    'all long setup combinations preserve Learn, mutes and report-only status',
    () async {
      await connect(rehearsal: true);
      expect(() => amp.prepareSettings(globalEq: true), throwsStateError);
      await amp.requestConfig();
      for (var i = 0; i < 128; i++) {
        route.driver.writes.clear();
        final channel = 1 + (i & 15);
        final action = amp.prepareSettings(
          midiChannel: channel,
          omni: i & 16 != 0,
          globalEq: i & 32 != 0,
          globalSoak: i & 64 != 0,
        );
        final persistent = [i & 31, 6, 1 | ((i & 32) >> 3) | ((i & 64) >> 1)];
        expect(GmSysex.decode(action.message).payload, [...persistent, 0]);
        await route.confirm(action);
        expect(route.sent, [
          GmSysex.requestConfig(),
          action.message,
          GmSysex.requestConfig(),
        ]);
        expect(amp.config!.bytes, [...persistent, 7]);
        expect(amp.channel, channel);
        expect(amp.omni, i & 16 != 0);
      }
      expect(() => amp.prepareSettings(midiChannel: 16), throwsStateError);
      for (final payload in [
        [0, 0],
        [0, 0, 0, 8],
      ]) {
        route.reply(GmSysex.reportConfig(payload));
        expect(() => amp.prepareSettings(omni: true), throwsStateError);
      }
    },
  );

  for (final kind in ['mute', 'soak', 'setup']) {
    test(
      '$kind readback mismatch invalidates panel and never retries',
      () async {
        await connect(rehearsal: true);
        await amp.requestConfig();
        route.driver.writes.clear();
        route.ignoreChanges = true;
        final command = switch (kind) {
          'mute' => amp.prepareMute(true),
          'soak' => amp.prepareSoak(amp.rawValues[30] == 0 ? 124 : 0),
          _ => amp.prepareSettings(midiChannel: 11, omni: true),
        };
        await expectLater(route.confirm(command), throwsStateError);
        expect(amp.panelCurrent, isFalse);
        expect(amp.channel, 1);
        expect(amp.omni, isFalse);
        expect(amp.error, contains('unverified'));
        await expectLater(route.confirm(command), throwsStateError);
        expect(route.sent, [
          if (kind != 'soak') GmSysex.requestConfig(),
          command.message,
          kind == 'soak'
              ? GmSysex.requestEditBuffer()
              : GmSysex.requestConfig(),
        ]);
      },
    );
  }

  test(
    'STORE interrupts every proposal and disarming cannot revive it',
    () async {
      await connect(rehearsal: true);
      await amp.requestConfig();
      route.driver.writes.clear();
      for (final prepare in <PhysicalOperation Function()>[
        () => amp.prepareRecall(1),
        () => amp.prepareMute(true),
        () => amp.prepareSoak(62),
        () => amp.prepareSettings(globalEq: true),
        () => amp.preparePedal(7, 99),
        () => amp.preparePedal(20, 12),
      ]) {
        final command = prepare();
        final plan = route.midi.prepareWrite([command.message]);
        route.reply([0xb0, 80, 127]);
        expect(prepare, throwsStateError);
        expect(plan.authorize, throwsStateError);
        route.reply([0xb0, 80, 0]);
        await expectLater(route.confirm(command), throwsStateError);
      }
      expect(route.sent, isEmpty);
    },
  );

  test(
    'an echo and wrong stored report fail recall without another PC',
    () async {
      await connect(rehearsal: true);
      route.driver.onWrite = (message) {
        route.reply(message);
        route.reply(route.model.exchange(GmSysex.requestPreset(19)));
      };
      await expectLater(route.confirm(amp.prepareRecall(20)), throwsStateError);
      expect(amp.panelCurrent, isFalse);
      expect(amp.slotKnown, isFalse);
      expect(route.sent, [
        [0xc0, 20],
      ]);
    },
  );

  test(
    'audition uses only Live CCs and respects unknown and global EQ',
    () async {
      await connect(rehearsal: true);
      final tone = {
        ...defaultValues,
        12: 96,
        26: 80,
        30: 124,
        9: 127,
        7: 34,
        20: 44,
      };
      await expectLater(amp.audition(tone), throwsStateError);
      // The audition below uses channel 1, with receiver Omni off.
      route.config[0] = 0;
      for (final global in [null, true, false]) {
        if (global != null) {
          route.config[2] = global ? 5 : 1;
          await amp.requestConfig();
        }
        route.driver.writes.clear();
        route.enableLive();
        await amp.audition(tone);
        final expected = [
          31,
          57,
          56,
          64,
          21,
          22,
          23,
          if (global == false) ...[24, 25],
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
        ];
        expect(route.sent, [
          for (final cc in expected) [0xb0, cc, cc == 12 ? 116 : tone[cc]!],
          GmSysex.requestEditBuffer(),
        ]);
        expect(amp.panelCurrent, isTrue);
        expect(amp.error, isNull);
      }
    },
  );

  test(
    'isolated addressed reads match both bank reads without recall',
    () async {
      await connect();
      final current = amp.rawValues;
      final dump = await amp.readMatchingBank();
      expect(route.sent, [GmSysex.requestBank(), GmSysex.requestBank()]);
      final bank = GmSysex.decode(dump).bank;
      // Use a dedicated consumer for stored-address reports, as the slot probe
      // does. The interactive session interprets such reports as recall events.
      await route.input.cancel();
      final replies = <GmFrame>[];
      route.input = route.midi.messages.listen(
        (bytes) => replies.add(GmSysex.decode(bytes)),
      );
      for (var slot = 0; slot < 128; slot++) {
        await route.midi.send(GmSysex.requestPreset(slot));
        expect(replies, hasLength(slot + 1));
        final frame = replies.last;
        expect(frame.fromAmp && !frame.isEditBuffer, isTrue);
        expect(frame.slot, slot);
        expect(frame.preset.bytes, bank[slot].bytes);
      }
      expect(route.sent.every(GmSysex.isReadRequest), isTrue);
      expect(amp.slotKnown, isFalse);
      expect(amp.rawValues, current);
    },
  );

  test(
    'changing an approved byte, canceling or replacing a route blocks dispatch',
    () async {
      await connect(rehearsal: true);
      final command = amp.preparePedal(20, 65);
      final canceled = route.midi.prepareWrite([command.message])..cancel();
      expect(canceled.authorize, throwsStateError);
      final wrong = route.midi.prepareWrite([
        [0xb0, 20, 64],
      ]).authorize();
      await expectLater(command.execute(wrong.send), throwsStateError);
      expect(wrong.active, isFalse);
      expect(route.sent, isEmpty);
      await amp.refresh();
      final stale = amp.prepareSoak(62);
      final plan = route.midi.prepareWrite([stale.message]);
      await route.midi.disconnect();
      amp.disconnect();
      await route.midi.connect('A', 'A');
      amp.connect(route.midi.send);
      await amp.refresh();
      expect(plan.authorize, throwsStateError);
      await expectLater(route.confirm(stale), throwsStateError);
      expect(route.sent, [
        GmSysex.requestEditBuffer(),
        GmSysex.requestEditBuffer(),
      ]);
    },
  );
}
