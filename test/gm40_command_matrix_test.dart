// Deterministic Deluxe 40 codec checks. No driver or hardware is involved.
// Controller functions come from §8.3. Quantization, packed offsets, compact
// setup and ACK variants are software expectations, not new physical evidence.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/amp/midi.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/live_controllers.dart';
import 'package:openmeister40/protocol/gm36.dart';
import 'package:openmeister40/protocol/settings.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'support/gm40_command_cases.dart' as fx;

void _bytes(List<int> actual, List<int> expected) {
  if (!listEquals(actual, expected)) expect(actual, expected);
}

void _reject(List<int> bytes) {
  expect(() => GmSysex.decode(bytes), throwsFormatException);
  expect(GmSysex.isReadRequest(bytes), isFalse);
}

GmFrame _check(
  List<int> generated,
  int command,
  List<int> payload, {
  bool amp = false,
}) {
  final expected = fx.frame(command, payload, amp: amp);
  _bytes(generated, expected);
  final decoded = GmSysex.decode(expected);
  if (decoded.command != command || decoded.fromAmp != amp) {
    fail('Direction or command mismatch for opcode $command');
  }
  _bytes(decoded.payload, payload);
  final read = !amp && const {0, 1, 16}.contains(command);
  if (GmSysex.isReadRequest(expected) != read) {
    fail('Wrong read policy for $command');
  }
  return decoded;
}

void main() {
  test('§8.3 CC bindings, transient fields and narrower Live allowlist', () {
    expect(parameters.map((p) => p.cc), fx.chart.keys);
    expect(byCc.map((k, v) => MapEntry(k, v.id)), fx.chart);
    expect(
      parameters.where((p) => p.isTransient).map((p) => p.cc).toSet(),
      fx.transient,
    );
    expect(
      parameters.where((p) => p.isSwitch).map((p) => p.cc).toSet(),
      fx.switches,
    );
    expect(liveControllers, fx.chart.keys.toSet()..removeAll([7, 9, 20, 30]));
    // Slot indication, low delay and STORE are outside the manual chart.
    for (final cc in [16, 36, 80]) {
      expect(byCc.containsKey(cc), isFalse);
      expect(ccToSysex({cc: 127}), isEmpty);
    }
  });

  for (final entry in fx.chart.entries) {
    final cc = entry.key;
    test(
      'CC$cc ${entry.value} • all channels, values and editor projection',
      () {
        final parameter = byCc[cc]!;
        final labels =
            fx.labels[cc] ??
            (fx.switches.contains(cc) ? ['Off', 'On'] : <String>[]);
        expect(parameter.choices, labels);
        for (var v = 0; v < 128; v++) {
          for (var ch = 1; ch <= 16; ch++) {
            final wire = [0xb0 | (ch - 1), cc, v];
            _bytes(ControlChange(ch, cc, v).encode(), wire);
            final parsed = AmpMessage.decode(wire);
            if (parsed is! ControlChange ||
                parsed.channel != ch ||
                parsed.cc != cc ||
                parsed.value != v) {
              fail('CC$cc on MIDI channel $ch at $v');
            }
          }
          final index = fx.choice(cc, v);
          final canonical =
              fx.representatives[cc]?[index] ??
              (fx.switches.contains(cc) ? 127 * index : v);
          expect(parameter.indexFor(v), index);
          expect(parameter.rawFor(index), canonical);
          if (labels.isNotEmpty) expect(parameter.display(v), labels[index]);
          if (fx.transient.contains(cc)) {
            expect(ccToSysex({cc: v}), isEmpty);
          } else if (cc == 26) {
            expect(ccToSysex({26: v}, original: {12: 255}), {12: 192 + v ~/ 2});
          } else if (cc == 12) {
            expect(ccToSysex({12: v}), {12: v * 2});
          } else {
            // Nearest 8-bit expansion is 2v below midpoint, 2v+1 above.
            final stored = labels.isEmpty
                ? 2 * v + (v >= 64 ? 1 : 0)
                : canonical;
            expect(ccToSysex({cc: v}), {cc: stored});
            expect(sysexToCc({cc: stored}), {cc: canonical});
          }
        }
        for (final bad in [-1, 128]) {
          expect(() => ControlChange(1, cc, bad), throwsRangeError);
          expect(() => parameter.indexFor(bad), throwsRangeError);
        }
      },
    );
  }

  test(
    'candidate SysEx selectors use representatives, switches use nonzero',
    () {
      // Individual parameter reports are distinct from CC sector thresholds.
      // Keep the convention explicit until hardware boundary traces exist.
      for (var v = 0; v < 128; v++) {
        for (final id in [30, 31, ...fx.switches]) {
          final selector = fx.representatives[id];
          final expected = selector == null
              ? (v == 0 ? 0 : 127)
              : selector[fx.choice(id, v)];
          expect(sysexToCc({id: v}), {id: expected});
          expect(() => sysexToCc({id: v + 128}), throwsFormatException);
        }
      }
    },
  );

  test('Program Change 1A through 32D on all channels, no STORE action', () {
    for (var channel = 1; channel <= 16; channel++) {
      var program = 0;
      for (var bank = 1; bank <= 32; bank++) {
        for (final button in ['A', 'B', 'C', 'D']) {
          final bytes = [0xc0 | (channel - 1), program];
          _bytes(ProgramChange(channel, program).encode(), bytes);
          final decoded = AmpMessage.decode(bytes) as ProgramChange;
          expect(
            (decoded.channel, decoded.program, decoded.bank, decoded.button),
            (channel, program, bank, button),
          );
          program++;
        }
      }
    }
  });

  test('malformed channel messages, lengths and channel boundaries', () {
    for (var status = 0; status < 256; status++) {
      for (var length = 1; length <= 4; length++) {
        final bytes = [status, ...List.filled(length - 1, 0)];
        final valid =
            (status >= 176 && status <= 191 && length == 3) ||
            (status >= 192 && status <= 207 && length == 2);
        expect(AmpMessage.decode(bytes) != null, valid);
      }
    }
    for (final bad in [-1, 128]) {
      expect(() => ControlChange(1, bad, 0), throwsRangeError);
      expect(() => ProgramChange(16, bad), throwsRangeError);
      for (final bytes in [
        [0xb0, bad, 0],
        [0xbf, 0, bad],
        [0xc0, bad],
      ]) {
        expect(AmpMessage.decode(bytes), isNull);
      }
    }
    for (final ch in [0, 17]) {
      expect(() => ControlChange(ch, 1, 0), throwsRangeError);
      expect(() => ProgramChange(ch, 0), throwsRangeError);
    }
  });

  test('delay interpolation, candidate paired CC4/36 and CC12/26 packing', () {
    for (var ms = 51; ms <= 1360; ms++) {
      expect(delayRawForMs(ms), ((ms - 51) * 127 + 654) ~/ 1309);
    }
    for (var high = 0; high < 128; high++) {
      expect(delayMsForRaw(high), 51 + (1309 * high + 63) ~/ 127);
      for (var low = 0; low < 128; low++) {
        final value = delayFromControllers(high, low);
        if (value != high * 2 + (low < 64 ? 0 : 1)) {
          fail('Paired delay $high/$low');
        }
      }
      for (var type = 0; type < 4; type++) {
        expect(modulationControl(type, high), 32 * type + high ~/ 4);
        // Explicit CC26 wins over the rate embedded in CC12.
        expect(ccToSysex({12: 32 * type + 31, 26: high}), {
          12: 64 * type + high ~/ 2,
        });
      }
    }
    expect(() => ccToSysex({26: 1}), throwsArgumentError);
  });

  test(
    'all native knob levels, original low bits and independent record offsets',
    () {
      final base = fx.record(75);
      final initial = GmPreset.fromBytes(base);
      for (final pair in fx.pairOffset.entries) {
        final id = pair.key;
        for (var v = 0; v < 256; v++) {
          final expected = base.toList()
            ..[pair.value] = v ~/ 128
            ..[pair.value + 1] = v % 128;
          final preset = GmPreset.fromValues({
            ...initial.values,
            id: v,
          }, base: initial);
          _bytes(preset.bytes, expected);
          expect(GmPreset.fromBytes(expected).values[id], v);
          final projected = sysexToCc({id: v});
          if (id == 12) {
            final rate = v % 64;
            expect(projected, {
              12: (v ~/ 64) * 32,
              26: rate * 2 + (rate >= 32 ? 1 : 0),
            });
          } else {
            expect(projected, {id: v ~/ 2});
          }
          expect(ccToSysex(projected, original: {id: v}), {id: v});
        }
      }
    },
  );

  test('every packed selector combination preserves all opaque fields', () {
    final base = fx.record(65);
    for (var flags = 0; flags < 80; flags++) {
      for (final gate in [0, 1]) {
        final data = base.toList()
          ..[30] = 0x54 + gate
          ..[31] = flags;
        final preset = GmPreset.fromBytes(data);
        final expected = {
          for (final pair in fx.pairOffset.entries)
            pair.key: 128 * data[pair.value] + data[pair.value + 1],
          63: gate * 127,
          31: [0, 42, 84, 126][flags % 4],
          64: (flags & 4) == 0 ? 0 : 127,
          55: (flags & 8) == 0 ? 0 : 127,
          30: [0, 31, 62, 93, 124][flags ~/ 16],
        };
        expect(preset.values, expected);
        _bytes(GmPreset.fromValues(expected, base: preset).bytes, data);
      }
    }
  });

  test(
    'SysEx parameter envelopes for every chart ID and auxiliary report ID',
    () {
      // Opcode 04 can carry a numeric pair independently of whether hardware
      // supports that parameter in this direction. No transport permission implied.
      for (final id in [...fx.chart.keys, 16, 36, 80]) {
        for (var raw = 0; raw <= 255; raw++) {
          final pair = [id, raw ~/ 128, raw % 128];
          for (final result in [
            _check(GmSysex.writeParameter(id, raw), 4, pair),
            _check(GmSysex.reportParameter(id, raw), 4, pair, amp: true),
          ]) {
            if (result.parameterId != id || result.value != raw) {
              fail('Parameter $id at $raw');
            }
          }
        }
      }
    },
  );

  test(
    'SysEx requests, writes, reports and bank order for all 128 addresses',
    () {
      _check(GmSysex.requestBank(), 1, []);
      _check(GmSysex.requestConfig(), 16, []);
      _check(GmSysex.requestEditBuffer(), 0, [127, 127, 0]);
      final records = List.generate(128, fx.record);
      final bank = records.map(GmPreset.fromBytes).toList();
      for (final (slot, preset) in bank.indexed) {
        final address = [0, 0, slot];
        final stored = [...address, ...records[slot]];
        final edit = [127, 127, slot, ...records[slot]];
        for (final f in [
          _check(GmSysex.requestPreset(slot), 0, address),
          _check(GmSysex.writePreset(slot, preset), 64, stored),
          _check(GmSysex.reportPreset(slot, preset), 64, stored, amp: true),
        ]) {
          expect(f.isEditBuffer, isFalse);
          expect(f.slot, slot);
        }
        final panel = _check(
          GmSysex.reportPreset(slot, preset, editBuffer: true),
          64,
          edit,
          amp: true,
        );
        expect(panel.isEditBuffer, isTrue);
        _bytes(panel.preset.bytes, records[slot]);
        _check(GmSysex.writeEditBuffer(preset), 64, [
          127,
          127,
          0,
          ...records[slot],
        ]);
      }
      final report = _check(
        GmSysex.reportBank(bank),
        65,
        records.expand((r) => r).toList(),
        amp: true,
      );
      for (final (slot, record) in records.indexed) {
        _bytes(report.bank[slot].bytes, record);
      }
    },
  );

  test('checked and candidate bare ACKs accept only status 127 as success', () {
    for (var status = 0; status < 128; status++) {
      final frame = fx.frame(79, [status], amp: true);
      for (final bytes in [frame, frame.toList()..removeAt(11)]) {
        expect(GmSysex.decode(bytes).acknowledged, status == 127);
        expect(GmSysex.isReadRequest(bytes), isFalse);
      }
    }
    for (final ok in [true, false]) {
      _check(GmSysex.reportAck(ok), 79, [ok ? 127 : 0], amp: true);
    }
  });

  test(
    'candidate extended setup combinations preserve mutes, Learn and status',
    () {
      for (var channel = 1; channel <= 16; channel++) {
        for (var flags = 0; flags < 8; flags++) {
          final omni = flags.isOdd, eq = flags & 2 != 0, soak = flags & 4 != 0;
          final muted = channel - 1;
          final original = [0, muted, 1, flags];
          final base = _check(
            GmSysex.reportConfig(original),
            80,
            original,
            amp: true,
          ).config;
          final desired = [
            muted + (omni ? 16 : 0),
            muted,
            1 + (eq ? 4 : 0) + (soak ? 32 : 0),
            0,
          ];
          final write = GmSettings.edit(
            base,
            midiChannel: channel,
            omni: omni,
            globalEq: eq,
            globalSoak: soak,
          );
          _check(write, 80, desired);
          expect(GmSettings.isWrite(write), isTrue);
          final result = GmSettings.apply(base, write);
          _bytes(result.bytes, desired.toList()..[3] = flags);
          expect(
            (
              result.midiChannel,
              result.omni,
              result.globalEq,
              result.globalSoak,
              result.midiLearn,
            ),
            (channel, omni, eq, soak, true),
          );
          expect(
            (result.speakerConnected, result.modified, result.fxAccess),
            (omni, eq, soak),
          );
          expect(
            (
              result.globalMute,
              result.modulationMuted,
              result.delayMuted,
              result.reverbMuted,
            ),
            (muted.isOdd, muted & 2 != 0, muted & 4 != 0, muted & 8 != 0),
          );
          final reply = GmSysex.decode(fx.frame(80, desired, amp: true)).config;
          expect(GmSettings.matches(result, reply), isTrue);
        }
      }
    },
  );

  test(
    'candidate compact setup inversion, distinct mute bits and omitted fields',
    () {
      for (var mask = 0; mask < 16; mask++) {
        for (var flags = 0; flags < 4; flags++) {
          final data = [flags, mask];
          final c = _check(
            GmSysex.reportConfig(data),
            80,
            data,
            amp: true,
          ).config;
          expect((c.globalSoak, c.globalEq), (flags.isEven, flags < 2));
          expect(
            (c.globalMute, c.delayMuted, c.reverbMuted, c.modulationMuted),
            (mask.isOdd, mask & 2 != 0, mask & 4 != 0, mask & 8 != 0),
          );
          expect([
            c.omni,
            c.midiChannel,
            c.modified,
            c.speakerConnected,
            c.midiLearn,
            c.fxAccess,
          ], everyElement(isNull));
          _check(
            GmSettings.edit(
              c,
              globalEq: !c.globalEq,
              globalSoak: !c.globalSoak,
            ),
            80,
            [3 - flags, mask],
          );
          expect(() => GmSettings.edit(c, omni: true), throwsUnsupportedError);
        }
      }
      for (final data in [
        [4, 0],
        [0, 16],
        [32, 0, 0, 0],
        [0, 0, 2, 0],
        [0, 0, 0, 8],
      ]) {
        final config = GmSysex.decode(fx.frame(80, data, amp: true)).config;
        expect(GmSettings.canEdit(config), isFalse);
        expect(() => GmSettings.edit(config), throwsFormatException);
      }
    },
  );

  test('GM40 and GM36 endpoint separation including passive identity', () {
    // CC and PC messages have no member ID. Model separation here is SysEx only.
    final record = fx.record(0);
    final payloads = <int, List<int>>{
      0: [0, 0, 127],
      1: [],
      16: [],
      4: [29, 0, 1],
      64: [0, 0, 127, ...record],
      65: List.filled(4096, 0),
      79: [127],
      80: [0, 0, 0, 0],
    };
    for (final entry in payloads.entries) {
      for (final amp in [true, false]) {
        final bytes = fx.frame(entry.key, entry.value, amp: amp);
        expect(() => Gm36Sysex.decode(bytes), throwsFormatException);
        expect(Gm36Sysex.isReadRequest(bytes), isFalse);
        // Generate foreign fixtures with a valid checksum for their own ID.
        final foreign = bytes.toList();
        final other = amp ? 6 : 5;
        foreign[foreign.length - 2] ^= foreign[7] ^ other;
        foreign[7] = other;
        _reject(foreign);
      }
    }
    for (var device = 0; device < 128; device++) {
      final id = [
        240,
        126,
        device,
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
      final identity = GmIdentity.tryDecode(id)!;
      expect((identity.deviceId, identity.firmware), (device, '1.16'));
      expect(Gm36Identity.tryDecode(id), isNull);
      _reject(id);
      id[10] = 6;
      expect(GmIdentity.tryDecode(id), isNull);
    }
  });

  test(
    'reject malformed fields, valid-XOR illegal shapes and unknown opcodes',
    () {
      for (var code = 0; code < 128; code++) {
        if (!const {0, 1, 4, 16, 64, 65, 79, 80}.contains(code)) {
          for (final amp in [true, false]) {
            _reject(fx.frame(code, [29, 0, 1], amp: amp));
          }
        }
      }
      final record = fx.record(12);
      for (final frame in [
        fx.frame(0, [127, 127, 1]),
        fx.frame(0, [0, 127, 0]),
        fx.frame(0, [0, 0, 1], amp: true),
        fx.frame(1, [], amp: true),
        fx.frame(16, [], amp: true),
        fx.frame(1, [0]),
        fx.frame(4, [56, 2, 0]),
        fx.frame(4, [29, 0]),
        fx.frame(4, [29, 0, 0, 1]),
        fx.frame(64, [127, 127, 1, ...record]),
        fx.frame(64, [127, 0, 0, ...record], amp: true),
        fx.frame(65, List.filled(4096, 0)),
        fx.frame(65, List.filled(4095, 0), amp: true),
        fx.frame(65, List.filled(4096, 0)..last = 80, amp: true),
        fx.frame(79, [127]),
        fx.frame(79, [127, 0], amp: true),
        fx.frame(80, [0, 0, 0], amp: true),
        fx.frame(80, [0]),
        for (final offset in fx.pairOffset.values)
          fx.frame(64, [
            0,
            0,
            0,
            ...(record.toList()..[offset] = 2),
          ], amp: true),
        for (var flags = 80; flags < 128; flags++)
          fx.frame(64, [
            0,
            0,
            127,
            ...(record.toList()..[31] = flags),
          ], amp: true),
      ]) {
        _reject(frame);
      }
      for (final bytes in [
        fx.frame(0, [0, 0, 127]),
        fx.frame(1, []),
        fx.frame(4, [29, 1, 42]),
        fx.frame(16, []),
        fx.frame(64, [0, 0, 1, ...record], amp: true),
        fx.frame(65, List.filled(4096, 0), amp: true),
        fx.frame(79, [127], amp: true),
        fx.frame(80, [0, 0], amp: true),
      ]) {
        for (final index in {
          0,
          3,
          7,
          8,
          9,
          bytes.length - 2,
          bytes.length - 1,
        }) {
          _reject(bytes.toList()..[index] ^= 1);
        }
        _reject(bytes.sublist(0, bytes.length - 1));
        _reject([...bytes, 247]);
      }
      for (final bad in [-1, 128]) {
        expect(() => GmSysex.requestPreset(bad), throwsArgumentError);
        expect(() => GmSysex.writeParameter(bad, 0), throwsArgumentError);
      }
      for (final bad in [-1, 256]) {
        expect(() => GmSysex.reportParameter(29, bad), throwsRangeError);
      }
    },
  );
}
