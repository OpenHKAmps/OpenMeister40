// Offline only. No Flutter bindings, driver, network client or MIDI output.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/protocol/sysex.dart';

const _usage =
    'dart tool/analyze_probe.dart CAPTURE_DIR [--output NEW.json] [--details]';
const _steps = ['config', 'panel', 'bank1', 'bank2'];

/// Invalid input never supplies a filename, device name or exception text
/// to the exported report. This message always comes from the analyzer.
final class ProbeError implements Exception {
  ProbeError(this.message);
  final String message;
}

void _require(bool condition, String message) {
  if (!condition) throw ProbeError(message);
}

bool _equal(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

List<int> _read(Directory directory, String name, int limit) {
  final file = File.fromUri(directory.uri.resolve(name));
  _require(
    FileSystemEntity.typeSync(file.path, followLinks: false) ==
        FileSystemEntityType.file,
    'Missing file, nonregular file or symbolic link.',
  );
  _require(file.lengthSync() <= limit, 'Oversized capture file.');
  return file.readAsBytesSync();
}

/// Only canonical probe basenames may be read. Check every listed
/// file against its declared digest before interpreting any SysEx.
Map<String, List<int>> _files(Directory directory) {
  final lines = LineSplitter.split(
    utf8.decode(_read(directory, 'SHA256SUMS', 131072)),
  );
  final pattern = RegExp(
    r'^([a-f0-9]{64})  (report\.json|(?:(?:config|panel|bank1|bank2)(?:-request)?|rx-[0-9]{1,3}-(?:invalid|echo|unrelated))\.syx)$',
  );
  final files = <String, List<int>>{};
  for (final line in lines) {
    final match = pattern.firstMatch(line);
    if (match == null) throw ProbeError('Invalid manifest entry.');
    final name = match[2]!;
    _require(
      files.length < 520 && !files.containsKey(name),
      'Duplicate or excessive manifest entries.',
    );
    final bytes = _read(
      directory,
      name,
      name == 'report.json' ? 1048576 : 65536,
    );
    _require(sha256.convert(bytes).toString() == match[1], 'SHA-256 mismatch.');
    files[name] = bytes;
  }
  _require(files.containsKey('report.json'), 'Missing report manifest entry.');
  for (final entry in directory.listSync(followLinks: false)) {
    final name = entry.uri.pathSegments.last;
    if (name.endsWith('.syx')) {
      _require(files.containsKey(name), 'Unlisted SysEx file.');
    }
  }
  return files;
}

List<int> _request(String step) => switch (step) {
  'config' => GmSysex.requestConfig(),
  'panel' => GmSysex.requestEditBuffer(),
  _ => GmSysex.requestBank(),
};

String _classify(List<int> bytes, String step, Map<String, int> observed) {
  _require(
    bytes.length >= 4 && _equal(bytes.sublist(0, 4), [0xf0, 0, 32, 68]),
    'Unexpected manufacturer prefix.',
  );
  final GmFrame frame;
  try {
    frame = GmSysex.decode(bytes);
  } on FormatException {
    return 'invalid';
  }
  final label = switch (frame.command) {
    0 => 'slot request',
    1 => 'bank request',
    0x10 => 'config request',
    4 => 'parameter',
    0x40 => frame.isEditBuffer ? 'edit buffer' : 'stored slot',
    0x41 => 'bank',
    0x4f => frame.acknowledged ? 'ACK' : 'NAK',
    0x50 => frame.config.compact ? 'compact config' : 'extended config',
    _ => 'unknown',
  };
  final key = '${frame.fromAmp ? "amplifier" : "host"} $label';
  observed[key] = (observed[key] ?? 0) + 1;
  if (!frame.fromAmp) {
    return _equal(bytes, _request(step)) ? 'echo' : 'unrelated';
  }
  final matches = switch (step) {
    'config' => frame.command == 0x50,
    'panel' => frame.command == 0x40 && frame.isEditBuffer,
    _ => frame.command == 0x41,
  };
  return matches ? 'reply' : 'unrelated';
}

final class ProbeAnalysis {
  ProbeAnalysis._(this.report, this.details);

  /// Allowlisted field names, counts and relative timings only.
  final Map<String, Object?> report;

  /// Private numeric deltas. Never embedded in [report].
  final List<String> details;
  bool get complete => report['complete'] == true;
}

List<Map<String, Object>> _deltas(
  List<int> first,
  List<int> second,
  List<String> details,
) {
  final left = GmSysex.decode(first).bank;
  final right = GmSysex.decode(second).bank;
  final changed = <Map<String, Object>>[];
  for (var i = 0; i < 128; i++) {
    final a = left[i], b = right[i];
    if (_equal(a.bytes, b.bytes)) continue;
    final controls = <int>[];
    final reserved = <int>[];
    for (final id in a.values.keys) {
      if (a.values[id] == b.values[id]) continue;
      controls.add(id);
      details.add(
        'Slot ${i + 1} controller $id: ${a.values[id]} -> ${b.values[id]}',
      );
    }
    for (var j = 26; j <= 30; j++) {
      final mask = j == 30 ? 126 : 127;
      final before = a.bytes[j] & mask, after = b.bytes[j] & mask;
      if (before == after) continue;
      reserved.add(j);
      details.add('Slot ${i + 1} reserved offset $j: $before -> $after');
    }
    changed.add({
      'slot': i + 1,
      'controllers': controls,
      'reservedOffsets': reserved,
    });
  }
  return changed;
}

/// Verify the timeline independently of the probe's stored conclusion.
/// A matching hash says nothing about who produced a capture.
ProbeAnalysis analyzeProbe(Directory directory) => _analyze(directory).analysis;

/// Offline rehearsal needs the same manifest-verified bytes used by
/// the analyzer. Never include these private buffers in the exported report.
Map<String, List<int>> verifiedProbeReplies(Directory directory) {
  final capture = _analyze(directory);
  _require(capture.analysis.complete, 'Expected a complete stable capture.');
  return Map.unmodifiable(capture.replies);
}

({ProbeAnalysis analysis, Map<String, List<int>> replies}) _analyze(
  Directory directory,
) {
  final replies = <String, List<int>>{};
  final files = _files(directory);
  final meta = jsonDecode(utf8.decode(files.remove('report.json')!)) as Map;
  _require(meta['version'] == 1, 'Unsupported report version.');
  final hashes = meta['sha256'] as Map;
  final events = meta['events'] as List;
  final steps = meta['steps'] as Map;
  final failed = meta.containsKey('failure');
  _require(
    hashes.length == files.length && events.length == files.length,
    'Report coverage mismatch.',
  );
  final duration = meta['durationUs'] as int;
  _require(duration >= 0, 'Invalid capture duration.');
  final observed = <String, int>{};
  final summaries = <String, Map<String, Object>>{};
  final banks = <List<int>>[];
  var sentAt = 0;
  var previous = 0;
  String? active;
  for (final (index, event) in events.indexed) {
    final step = event['step'] as String;
    final kind = event['kind'] as String;
    final name = event['file'] as String;
    final bytes = files.remove(name);
    if (bytes == null || hashes[name] != sha256.convert(bytes).toString()) {
      throw ProbeError('Event file or embedded SHA-256 mismatch.');
    }
    final elapsed = event['elapsedUs'] as int;
    _require(
      elapsed >= previous && elapsed <= duration,
      'Invalid event timing.',
    );
    previous = elapsed;
    if (kind == 'request') {
      _require(
        summaries.length < 4 &&
            _steps[summaries.length] == step &&
            name == '$step-request.syx' &&
            _equal(bytes, _request(step)),
        'Unexpected request, order or direction.',
      );
      active = step;
      sentAt = elapsed;
      summaries[step] = {'echo': 0, 'invalid': 0, 'unrelated': 0};
      continue;
    }
    _require(
      active == step && event['sinceRequestUs'] == elapsed - sentAt,
      'Unpaired reply or invalid latency.',
    );
    final actual = _classify(bytes, step, observed);
    final expected = actual == 'reply' ? '$step.syx' : 'rx-$index-$actual.syx';
    _require(
      kind == actual && name == expected,
      'Observed frame disagrees with report.',
    );
    final summary = summaries[step]!;
    if (actual == 'reply') {
      replies[step] = List.unmodifiable(bytes);
      summary['replyUs'] = elapsed - sentAt;
      summary['replyBytes'] = bytes.length;
      if (step.startsWith('bank')) banks.add(bytes);
      active = null;
    } else {
      summary[actual] = (summary[actual] as int) + 1;
    }
  }
  _require(
    steps.length == summaries.length && (failed || summaries.length == 4),
    'Incomplete timeline.',
  );
  for (final step in summaries.keys) {
    final summary = summaries[step]!;
    final expected = summary.containsKey('replyUs')
        ? 'received'
        : summary['invalid'] == 0
        ? 'missing'
        : 'missing with malformed input';
    final pending =
        failed && step == active && steps[step] == 'dispatch pending';
    _require(
      steps[step] == expected || pending,
      'Reported step outcome is inconsistent.',
    );
    summary['outcome'] = pending ? 'dispatch pending' : expected;
  }
  final identical = banks.length == 2 ? _equal(banks.first, banks.last) : null;
  final complete =
      !failed &&
      identical == true &&
      summaries.values.every((v) => v['outcome'] == 'received');
  _require(
    meta.containsKey('identicalBanks') &&
        identical == meta['identicalBanks'] &&
        complete == meta['complete'],
    'Reported bank comparison or completion is inconsistent.',
  );
  final details = <String>[];
  final analysis = ProbeAnalysis._({
    'schema': 1,
    'declaredSynthetic': (meta['target'] as Map).containsKey('synthetic'),
    'verifiedFiles': events.length + 1,
    'complete': complete,
    'probeFailed': failed,
    'steps': summaries,
    'incomingFrames': observed,
    'bankReplies': banks.length,
    'identicalBanks': identical,
    'slotChanges': identical == null
        ? null
        : _deltas(banks.first, banks.last, details),
  }, details);
  return (analysis: analysis, replies: replies);
}

void main(List<String> args) {
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(_usage);
    return;
  }
  String? output;
  var details = false;
  try {
    if (args.isEmpty || args.first.startsWith('-')) {
      throw const FormatException();
    }
    for (var i = 1; i < args.length; i++) {
      if (args[i] == '--details' && !details) {
        details = true;
      } else if (args[i] == '--output' &&
          output == null &&
          i + 1 < args.length &&
          !args[i + 1].startsWith('-')) {
        output = args[++i];
      } else {
        throw const FormatException();
      }
    }
  } on FormatException {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  try {
    final directory = Directory(args.first);
    final result = analyzeProbe(directory);
    final text = const JsonEncoder.withIndent('  ').convert(result.report);
    if (output == null) {
      stdout.writeln(text);
    } else {
      final file = File(output);
      _require(
        !Directory(file.parent.resolveSymbolicLinksSync()).uri
            .toString()
            .startsWith(
              Directory(directory.resolveSymbolicLinksSync()).uri.toString(),
            ),
        'Choose a new report outside the evidence directory.',
      );
      file.createSync(exclusive: true);
      file.writeAsStringSync('$text\n', flush: true);
    }
    if (details) {
      for (final line in result.details) {
        stderr.writeln(line);
      }
    }
    if (!result.complete) exitCode = 2;
  } on ProbeError catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on FileSystemException {
    stderr.writeln('Unable to read capture or create new report.');
    exitCode = 1;
  } on Object {
    stderr.writeln('Invalid capture metadata.');
    exitCode = 1;
  }
}
