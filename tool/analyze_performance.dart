// Strict offline profiles for single observed experiments. No output device.
// dart tool/analyze_performance.dart bypass|mute|gain|voice DIR [--details]
// dart tool/analyze_performance.dart volume PEDALS [RECOVERY] [--details]
// Without a paired recovery, volume always exits 2 even when the prefix is
// valid. Exit 1 indicates malformed evidence or a plan/readback mismatch.
import 'dart:convert';
import 'dart:io';

import 'package:openmeister40/protocol/sysex.dart';

import 'analyze_probe.dart' show verifiedProbeReplies;

import 'analyze_controls.dart'
    show ControlError, ControlEvent, verifiedControlEvents;

part 'analyze_setup.dart';

typedef _Bytes = List<int>;
typedef _Report = Map<String, Object?>;
typedef _Snapshot = ({GmFrame panel, GmFrame config, GmFrame bank});

void _check(bool ok, String message) {
  if (!ok) throw ControlError(message);
}

bool _equal(_Bytes a, _Bytes b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _same(_Bytes a, _Bytes b, String reason) => _check(_equal(a, b), reason);

final class _Reader {
  _Reader(Directory folder) : rows = verifiedControlEvents(folder);
  final List<ControlEvent> rows;
  int index = 0;
  int sentAt = 0;

  ControlEvent _event(bool tx) {
    _check(index < rows.length, 'Interrupted sequence.');
    final row = rows[index++];
    _check(row.tx == tx, 'Unexpected direction or extra traffic.');
    return row;
  }

  void send(_Bytes expected) {
    final row = _event(true);
    _same(row.bytes, expected, 'Unexpected outgoing command.');
    sentAt = row.us;
  }

  GmFrame receive(int command) {
    final row = _event(false);
    _check(row.us > sentAt, 'Invalid reply interval.');
    final frame = GmSysex.decode(row.bytes);
    _check(frame.fromAmp && frame.command == command, 'Unexpected response.');
    if (command == 64) {
      _check(frame.isEditBuffer, 'Expected panel, received stored slot.');
    }
    if (command == 80) {
      _check(frame.payload.length == 4, 'Expected extended configuration.');
    }
    return frame;
  }

  GmFrame query(_Bytes bytes, int command) {
    send(bytes);
    return receive(command);
  }

  GmFrame panel() => query(GmSysex.requestEditBuffer(), 64);
  GmFrame config() => query(GmSysex.requestConfig(), 80);
  GmFrame bank() => query(GmSysex.requestBank(), 65);

  _Snapshot begin() {
    final setup = config();
    final first = bank();
    _same(first.payload, bank().payload, 'Initial bank reads differ.');
    final current = panel();
    _same(current.payload, panel().payload, 'Initial panel reads differ.');
    return (panel: current, config: setup, bank: first);
  }

  // A native parameter operation has one amplifier report. A CC has an exact
  // channel-message echo followed by a distinct report from the amplifier.
  GmFrame control(int id, int value) {
    final bytes = [176, id, value];
    send(bytes);
    final echo = _event(false);
    _same(echo.bytes, bytes, 'Missing or altered CC echo.');
    _check(echo.us > sentAt, 'Invalid echo interval.');
    return receive(id == 31 ? 64 : 4);
  }

  int get responseUs => rows[index - 1].us - sentAt;

  void done() => _check(index == rows.length, 'Unexpected trailing traffic.');
}

final class _Experiment {
  _Experiment(Directory dir, this.details) : reader = _Reader(dir);
  _Reader reader;
  final bool details;
  late final _Snapshot baseline = reader.begin();
  final steps = <_Report>[];
  int? voiceStatus;

  void _panel(GmFrame panel) {
    _same(
      panel.payload,
      baseline.panel.payload,
      'Unexpected panel or opaque byte change.',
    );
  }

  void _config(GmFrame config, {int? mask, bool voice = false}) {
    final expected = baseline.config.payload.toList();
    if (mask != null) expected[1] = mask;
    if (voice) {
      // Only the candidate modified bit may vary on channel selection.
      final actual = config.payload[3];
      _check((actual ^ expected[3]) & ~2 == 0, 'Unexpected voice status.');
      voiceStatus = actual;
      expected[3] = actual;
    }
    _same(config.payload, expected, 'Unexpected configuration or status bit.');
  }

  void _parameter(GmFrame frame, int id, int value) {
    _check(
      frame.parameterId == id && frame.value == value,
      'Native parameter mismatch.',
    );
  }

  void switches(bool mute) {
    _check(baseline.config.payload[1] == 0, 'Switch baseline is not clear.');
    // Observed extended-format byte 1. Do not derive the masks from GmConfig.
    final masks = mute ? {9: 1} : {54: 8, 53: 4, 52: 2};
    for (final entry in masks.entries) {
      for (final engage in [true, false]) {
        final value = engage == mute ? 127 : 0;
        final mask = engage ? entry.value : 0;
        final native = reader.control(entry.key, value);
        final us = reader.responseUs;
        _parameter(native, entry.key, value);
        _panel(reader.panel());
        _config(reader.config(), mask: mask);
        steps.add({
          'cc': entry.key,
          'ccValue': value,
          'configByte1': mask,
          'reportUs': us,
        });
      }
    }
  }

  // Permit the high and low data bytes for one field only. Rebuild from the
  // original record so every opaque bit and the panel address must match.
  void _level(GmFrame panel, int field, int value) {
    final expected = baseline.panel.payload.toList();
    final offset = 3 + (field == 56 ? 0 : 6);
    expected[offset] = value >> 7;
    expected[offset + 1] = value & 127;
    _same(
      panel.payload,
      expected,
      'Pedal and panel disagree or unrelated bytes changed.',
    );
  }

  GmFrame pedal(bool gain) {
    final id = gain ? 20 : 7, field = gain ? 56 : 57;
    final initial = baseline.panel.preset.values[field]!;
    late GmFrame last;
    int? prior;
    for (final value in [126, 127]) {
      final report = reader.control(id, value);
      final us = reader.responseUs;
      _check(report.parameterId == field, 'Wrong pedal report ID.');
      last = reader.panel();
      _level(last, field, report.value);
      _config(reader.config());
      // This profile checks a particular pair of near-full-travel observations,
      // not a general pedal law. Other trajectories require a separate review.
      _check(
        gain ? report.value > (prior ?? initial) : report.value == initial - 1,
        'Unexpected pedal transition.',
      );
      prior = report.value;
      steps.add({
        'cc': id,
        'ccValue': value,
        'field': field,
        'sameAsOriginal': false,
        'reportUs': us,
        if (details) ...{'initial': initial, 'native': report.value},
      });
    }
    return last;
  }

  void restore(int field) {
    final value = baseline.panel.preset.values[field]!;
    reader.send(GmSysex.writeParameter(field, value));
    _parameter(reader.receive(4), field, value);
    final us = reader.responseUs;
    _panel(reader.panel());
    _config(reader.config());
    steps.add({'nativeRestore': field, 'sameAsOriginal': true, 'reportUs': us});
  }

  void recoverVolume(Directory recovery, GmFrame last) {
    reader.done();
    reader = _Reader(recovery);
    final start = reader.begin();
    _same(start.bank.payload, baseline.bank.payload, 'Recovery bank differs.');
    _same(
      start.panel.payload,
      last.payload,
      'Recovery did not start at last measured volume.',
    );
    _config(start.config);
    _same(reader.panel().payload, last.payload, 'Recovery confirmation drift.');
    restore(57);
  }

  void voice() {
    final original = baseline.panel.preset;
    _check(original.values[31] == 0, 'Expected Clean baseline.');
    final seen = <int>{};
    while (reader.index < reader.rows.length &&
        reader.rows[reader.index].bytes.first == 176) {
      final out = reader.rows[reader.index].bytes;
      _check(
        out.length == 3 &&
            const {42, 84, 126}.contains(out.last) &&
            seen.add(out.last),
        'Unexpected or repeated channel target.',
      );
      for (final selected in [out.last, 0]) {
        final spontaneous = reader.control(31, selected);
        final us = reader.responseUs;
        final panel = reader.panel();
        _same(
          panel.payload,
          spontaneous.payload,
          'Native and requested panels disagree.',
        );
        final current = panel.preset;
        _check(current.values[31] == selected, 'Wrong selected channel.');
        if (selected == 0) {
          _panel(panel);
        } else {
          // Allow the first seven native pairs, channel and boost only.
          final expected = baseline.panel.payload.toList();
          expected.setRange(3, 17, current.bytes);
          expected[34] = (expected[34] & 0x78) | (current.bytes[31] & 7);
          _same(
            panel.payload,
            expected,
            'Unexpected shared or opaque field change.',
          );
        }
        final setup = reader.config();
        _config(setup, voice: true);
        steps.add({
          'cc': 31,
          'ccValue': selected,
          'reportUs': us,
          'statusXor': setup.payload[3] ^ baseline.config.payload[3],
          'changedFields': [
            for (final entry in original.values.entries)
              if (entry.value != current.values[entry.key]) entry.key,
          ],
        });
      }
    }
    _check(seen.isNotEmpty, 'No channel cycle.');
  }

  _Report run(String profile, Directory? recovery) {
    final start = baseline;
    _check(
      profile == 'volume' || recovery == null,
      'Unexpected recovery argument.',
    );
    switch (profile) {
      case 'mute' || 'bypass':
        switches(profile == 'mute');
      case 'voice':
        voice();
      case 'gain':
        pedal(true);
        restore(56);
      case 'volume':
        final last = pedal(false);
        if (recovery == null) {
          reader.done();
          return {
            'profile': profile,
            'steps': steps,
            'complete': false,
            'sameFinalBank': null,
            'sameFinalPanel': false,
            'limit': 'No final bank in this trace. Supply the paired native recovery.',
          };
        }
        recoverVolume(recovery, last);
      default:
        throw ControlError('Unsupported profile.');
    }
    _same(reader.bank().payload, start.bank.payload, 'Final bank differs.');
    _panel(reader.panel());
    final end = reader.config();
    if (profile == 'voice') {
      _check(
        end.payload[3] == voiceStatus,
        'Status changed after channel return.',
      );
    }
    _config(end, voice: profile == 'voice');
    reader.done();
    return {
      'profile': profile,
      'steps': steps,
      'complete': true,
      'sameFinalBank': true,
      'sameFinalPanel': true,
      'sameFinalConfig': _equal(end.payload, start.config.payload),
      'finalStatusXor': end.payload[3] ^ start.config.payload[3],
      'limit': 'Only the recorded readbacks. No audio, device identity or other controller values established.',
    };
  }
}

Map<String, Object?> analyzePerformance(
  String profile,
  Directory dir, {
  Directory? recovery,
  Directory? probe,
  bool details = false,
}) {
  try {
    final experiment = _Experiment(dir, details);
    if (profile == 'relief') {
      if (probe == null || recovery == null) {
        throw ControlError('Relief needs both independent probe and recovery.');
      }
      return experiment.relief(probe, recovery);
    }
    _check(probe == null, 'Unexpected probe argument.');
    if (const {
      'checkedmute',
      'omni',
      'receiver',
      'identity',
      'audition',
    }.contains(profile)) {
      _check(recovery == null, 'Unexpected recovery argument.');
      return experiment.setup(profile);
    }
    return experiment.run(profile, recovery);
  } on ControlError {
    rethrow;
  } catch (_) {
    throw ControlError('Malformed capture, invalid checksum or read failure.');
  }
}

void main(List<String> args) {
  final details = args.isNotEmpty && args.last == '--details';
  final inputs = details ? args.sublist(0, args.length - 1) : args;
  if (inputs.length < 2 ||
      (inputs.first == 'relief'
          ? inputs.length != 4
          : inputs.length > 3 ||
                (inputs.length == 3 && inputs.first != 'volume'))) {
    stdout.writeln(
      'dart tool/analyze_performance.dart bypass|mute|gain|voice|volume DIR [VOLUME_RECOVERY] [--details]\n'
      'dart tool/analyze_performance.dart identity|checkedmute|omni|receiver|audition DIR\n'
      'dart tool/analyze_performance.dart relief RELIEF PROBE UNMUTE',
    );
    if (inputs.length != 1 || inputs.first != '--help') exitCode = 64;
    return;
  }
  try {
    final report = analyzePerformance(
      inputs.first,
      Directory(inputs[1]),
      probe: inputs.length == 4 ? Directory(inputs[2]) : null,
      recovery: inputs.length >= 3 ? Directory(inputs.last) : null,
      details: details,
    );
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
    if (report['complete'] != true) exitCode = 2;
  } on ControlError catch (e) {
    stderr.writeln(e.reason);
    exitCode = 1;
  }
}
