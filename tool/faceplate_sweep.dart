/// Test-only input adapter for a single Reverb sweep. Never opens an endpoint.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'analyze_probe.dart' show verifiedProbeReplies;

typedef ReverbSweep = ({
  List<int> panel,
  List<int> config,
  List<List<int>> updates,
  List<int>? readback,
});

/// Include 24 and 25, which share the same seven-bit projection but have
/// distinct displayed percentages. Exercise both directions and endpoints.
ReverbSweep syntheticSweep() {
  final amp = SimulatedAmp();
  final panel = amp.exchange(GmSysex.requestEditBuffer());
  const values = [0, 1, 24, 25, 127, 128, 254, 255, 25, 24, 1];
  final before = GmSysex.decode(panel).preset;
  final after = GmPreset.fromValues({
    ...before.values,
    29: values.last,
  }, base: before);
  return (
    panel: panel,
    config: amp.exchange(GmSysex.requestConfig()),
    updates: [for (final v in values) GmSysex.reportParameter(29, v)],
    readback: GmSysex.reportPreset(0, after, editBuffer: true),
  );
}

void _require(bool condition) {
  if (!condition) throw const FormatException();
}

/// This adapter accepts only the workstation's fixed filenames. Do not
/// interpret endpoints, image contents or paths from a private report.
Map<String, List<int>> _files(Directory root) {
  List<int> read(String name, int limit) {
    final file = File.fromUri(root.uri.resolve(name));
    _require(
      FileSystemEntity.typeSync(file.path, followLinks: false) ==
          FileSystemEntityType.file,
    );
    _require(file.lengthSync() <= limit);
    return file.readAsBytesSync();
  }

  const sizes = {
    'report.json': 65536,
    'messages.jsonl': 8 * 1024 * 1024,
    'backup.syx': GmSysex.maxLength,
    'connected.png': 16 * 1024 * 1024,
    'final.png': 16 * 1024 * 1024,
  };
  final checked = <String, List<int>>{};
  for (final line in LineSplitter.split(
    utf8.decode(read('SHA256SUMS', 4096)),
  )) {
    final parts = line.split('  ');
    _require(parts.length == 2);
    final name = parts.last;
    _require(sizes.containsKey(name) && !checked.containsKey(name));
    final bytes = read(name, sizes[name]!);
    _require(sha256.convert(bytes).toString() == parts.first);
    checked[name] = bytes;
  }
  _require(checked.length == sizes.length);
  return checked;
}

/// Validate framing and the expected setup before exposing any reports to
/// the fake driver. A mixed performance requires a different replay scenario.
ReverbSweep recordedSweep(Directory root, Directory? finalProbe) {
  try {
    final files = _files(root);
    final report = jsonDecode(utf8.decode(files['report.json']!)) as Map;
    if (report.containsKey('version')) {
      _require(
        report['version'] == 2 &&
            report['complete'] == true &&
            report['faceplate'] == true &&
            report['passiveUs'] is int,
      );
    }
    _require(listEquals(report['changes'] as List, [29]));
    const reads = [
      'panel',
      'config',
      'bank',
      'bank',
      'panel',
      'bank',
      'config',
    ];
    _require(listEquals(report['reads'] as List, reads));
    final bank = files['backup.syx']!;
    final hash = sha256.convert(bank).toString();
    _require(listEquals(report['banks'] as List, [hash, hash, hash]));
    final messages = const LineSplitter().convert(
      utf8.decode(files['messages.jsonl']!),
    );
    _require(
      messages.length == report['messages'] &&
          messages.length > reads.length &&
          messages.length < 20000,
    );
    final updates = <List<int>>[];
    late List<int> panel, config;
    var elapsed = 0;
    for (final (index, line) in messages.indexed) {
      final event = jsonDecode(line) as Map;
      final us = event['us'] as int;
      _require(us >= elapsed && us <= (report['durationUs'] as int));
      elapsed = us;
      final passive = index >= reads.length;
      _require(event['passive'] == passive && event['panel'] == true);
      if (report['passiveUs'] case final int seal) {
        _require(passive ? us >= seal : us <= seal);
      }
      final bytes = List<int>.unmodifiable(event['bytes'] as List);
      final frame = GmSysex.decode(bytes);
      _require(frame.fromAmp);
      if (passive) {
        _require(
          frame.command == 4 && frame.parameterId == 29 && frame.value <= 255,
        );
        final prior = updates.isEmpty
            ? GmSysex.decode(panel).preset.values[29]
            : GmSysex.decode(updates.last).value;
        _require(
          listEquals(
            event['changed'] as List,
            prior == frame.value ? [] : [29],
          ),
        );
        updates.add(bytes);
      } else {
        switch (reads[index]) {
          case 'panel':
            _require(frame.command == 0x40 && frame.isEditBuffer);
            panel = bytes;
          case 'config':
            _require(frame.command == 0x50);
            config = bytes;
          case 'bank':
            _require(frame.command == 0x41 && listEquals(bytes, bank));
        }
      }
    }
    final finalFrames = finalProbe == null
        ? null
        : verifiedProbeReplies(finalProbe);
    if (finalFrames != null) _require(listEquals(finalFrames['bank1'], bank));
    return (
      panel: panel,
      config: config,
      updates: updates,
      readback: finalFrames?['panel'],
    );
  } catch (_) {
    // Parser diagnostics may include raw JSON, filenames or hardware IDs.
    throw const FormatException(
      'Expected an intact faceplate Reverb sweep and, if provided, a matching final probe.',
    );
  }
}
