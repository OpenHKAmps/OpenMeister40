// Offline replay only. No application, platform driver or process imports.
// Usage and evidence limits: docs/command-replay.md.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'analyze_controls.dart' show analyzeControls, verifiedControlEvents;
import 'analyze_performance.dart' show analyzePerformance;
import 'analyze_probe.dart' show verifiedProbeReplies;

typedef _Bytes = List<int>;

const _controls = {
  'tone': [29, 21, 22, 23, 56, 57],
  'eq': [24, 25],
  'effects': [1, 4, 27, 28, 12, 26],
  'binary': [63, 64, 55],
  'newlive': [12, 12, 12, 26, 29],
};

const _performance = {
  'bypasstwo': 'bypass',
  'mute': 'mute',
  'voice': 'voice',
  'lead': 'voice',
  'ultra': 'voice',
  'gaintest': 'gain',
  'pedals': 'volume',
  'checkedmute': 'checkedmute',
  'identity': 'identity',
  'receiver': 'receiver',
  'omni': 'omni',
  'audition': 'audition',
  'relief': 'relief',
};

const _voices = {'voice': 42, 'lead': 84, 'ultra': 126};
const _identity = [0xf0, 0x7e, 0x7f, 6, 1, 0xf7];

/// Public failures name only fixed profiles and checks. Never print the
/// underlying filesystem exceptions, user-chosen paths or malformed input.
final class ReplayFailure implements Exception {
  ReplayFailure(this.reason);
  final String reason;
}

void _require(bool value, String reason) {
  if (!value) throw ReplayFailure(reason);
}

bool _equal(_Bytes a, _Bytes b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _directory(Directory dir) {
  _require(
    FileSystemEntity.typeSync(dir.path, followLinks: false) ==
        FileSystemEntityType.directory,
    'Expected regular capture directory.',
  );
}

_Bytes _file(Directory root, String name, int limit) {
  final f = File.fromUri(root.uri.resolve(name));
  _require(
    FileSystemEntity.typeSync(f.path, followLinks: false) ==
            FileSystemEntityType.file &&
        f.lengthSync() <= limit,
    'Missing or oversized detector evidence.',
  );
  return f.readAsBytesSync();
}

// Detector captures differ from control captures. A private scratch catalog
// may be present beside the manifest. It is neither opened nor authenticated.
List<({bool tx, int us, List<int> bytes})> _detectorEvents(Directory dir) {
  _directory(dir);
  for (final item in dir.listSync(followLinks: false)) {
    final name = item.uri.pathSegments.where((v) => v.isNotEmpty).last;
    _require(
      (item is Directory && name == 'memories') ||
          (item is File && (name == 'SHA256SUMS' || name == 'wire.jsonl')),
      'Unexpected detector inventory.',
    );
  }
  final wire = _file(dir, 'wire.jsonl', 150000);
  final manifest = ascii.decode(_file(dir, 'SHA256SUMS', 256));
  final expected = '${sha256.convert(wire)}  wire.jsonl';
  _require(
    manifest == expected ||
        manifest == '$expected\n' ||
        manifest == '$expected\r\n',
    'Detector manifest mismatch.',
  );
  final lines = const LineSplitter().convert(utf8.decode(wire));
  _require(
    lines.length >= 20 && lines.length <= 24 && lines.length.isEven,
    'Expected two detector sequences.',
  );
  var previous = -1;
  return lines.map((line) {
    final row = jsonDecode(line);
    _require(
      row is Map &&
          row.length == 3 &&
          row['us'] is int &&
          row['us'] >= 0 &&
          row['us'] >= previous &&
          ['tx', 'rx'].contains(row['dir']) &&
          row['bytes'] is List,
      'Invalid detector event or chronology.',
    );
    previous = row['us'] as int;
    final bytes = row['bytes'] as List;
    _require(
      bytes.length <= 4108 &&
          bytes.every((b) => b is int && b >= 0 && b <= 255),
      'Bad detector data.',
    );
    return (tx: row['dir'] == 'tx', us: previous, bytes: bytes.cast<int>());
  }).toList();
}

/// Validate two independent on-wire read sequences. An optional second panel
/// query precedes identity when the initial setup notification delayed it.
/// There is no disconnect marker in the trace, so this does not certify the
/// host's internal connection state or that permissions were revoked.
Map<String, Object?> verifyDetector(
  Directory dir,
  Map<String, List<int>> baseline,
) {
  final events = _detectorEvents(dir);
  var index = 0;
  _Bytes read(_Bytes request) {
    _require(index + 1 < events.length, 'Incomplete detector exchange.');
    final tx = events[index++], rx = events[index++];
    _require(
      tx.tx && !rx.tx && rx.us > tx.us && _equal(tx.bytes, request),
      'Unexpected detector command, direction or timing.',
    );
    return rx.bytes;
  }

  void compare(_Bytes request, String name) {
    _require(
      _equal(read(request), baseline[name]!),
      'Detector readback differs from baseline.',
    );
  }

  final panel = GmSysex.requestEditBuffer();
  var retries = 0;
  final identityTimes = <int>[];
  for (var pass = 0; pass < 2; pass++) {
    compare(panel, 'panel');
    if (index < events.length && _equal(events[index].bytes, panel)) {
      compare(panel, 'panel');
      retries++;
    }
    final identity = GmIdentity.tryDecode(read(_identity));
    _require(
      identity?.deviceId == 0 && identity?.firmware == '1.16',
      'Detector identity mismatch.',
    );
    identityTimes.add(events[index - 1].us - events[index - 2].us);
    compare(GmSysex.requestConfig(), 'config');
    compare(GmSysex.requestBank(), 'bank1');
    compare(GmSysex.requestBank(), 'bank2');
  }
  _require(index == events.length, 'Extra detector traffic.');
  return {
    'passes': 2,
    'additionalPanelReads': retries,
    'identityUs': identityTimes,
    'firmware': '1.16',
    'bankReads': 4,
    'readOnly': true,
  };
}

// The focused analyzers compare each experiment to its own starting bank.
// Also tie every observed bank and boundary panel to the common paired read.
int _crossCheck(
  Directory dir,
  Map<String, _Bytes> baseline, {
  bool start = true,
  bool end = true,
}) {
  final rows = verifiedControlEvents(dir);
  final panels = <_Bytes>[], configs = <_Bytes>[];
  var banks = 0;
  for (final event in rows) {
    if (event.tx || event.bytes.length < 12 || event.bytes[7] != 10) continue;
    final raw = event.bytes;
    switch (raw[9]) {
      case 65:
        _require(
          _equal(raw, baseline['bank1']!),
          'Bank differs across captures.',
        );
        banks++;
      case 64:
        panels.add(raw);
      case 80:
        configs.add(raw);
    }
  }
  _require(banks == (end ? 3 : 2), 'Unexpected bank count.');
  void boundary(_Bytes panel, _Bytes config) {
    _require(
      _equal(panel, baseline['panel']!),
      'Panel differs across captures.',
    );
    final actual = GmSysex.decode(config).config.bytes;
    final expected = GmSysex.decode(baseline['config']!).config.bytes;
    _require(
      actual.length == 4 &&
          expected.length == 4 &&
          _equal(actual.sublist(0, 3), expected.sublist(0, 3)) &&
          ((actual[3] ^ expected[3]) & ~2) == 0,
      'Setup drift beyond modified bit.',
    );
  }

  if (start) boundary(panels.first, configs.first);
  if (end) boundary(panels.last, configs.last);
  return banks;
}

bool _cycles(String name, Directory dir) {
  final result = analyzeControls(dir, details: true);
  _require(
    result['consistentReadbacks'] == true,
    'Control readbacks require review.',
  );
  final cycles = result['cycles'] as List;
  final expected = _controls[name]!;
  _require(cycles.length == expected.length, 'Unexpected control cycle count.');
  for (final (i, cycle) in cycles.indexed) {
    _require(cycle['cc'] == expected[i], 'Wrong control order.');
    if (name == 'newlive' && i < 3) {
      _require(
        (cycle['requested'] as int) ~/ 32 == i + 1,
        'Missing modulation type transition.',
      );
    }
    for (final stage in ['change', 'return']) {
      final row = cycle[stage];
      final echo = stage == 'change' || name == 'binary';
      _require(
        row['echoCount'] == (echo ? 1 : 0) &&
            row['nativeCount'] == 1 &&
            row['lastNativeMatchesReadback'] == true,
        'Missing or unexpected control feedback.',
      );
    }
  }
  return (result['final'] as Map)['modifiedBitChanged'] == true;
}

/// Replay the named recovered experiments. Exclude aborted attempts, unrelated
/// probe captures, simulated folders and anything outside the supplied roots.
Map<String, Object?> verifyCommands(
  Directory root,
  Directory original,
  Directory inspection,
) {
  var profile = 'baseline';
  try {
    _directory(root);
    _directory(original);
    _directory(inspection);
    final baseline = verifiedProbeReplies(original);
    _require(
      original.listSync(followLinks: false).length == 10,
      'Unexpected baseline inventory.',
    );
    Directory capture(String key) =>
        Directory.fromUri(root.uri.resolve('physical-$key/'));
    var banks = 0;
    final statusChanges = <String>[];
    for (final name in _controls.keys) {
      profile = name;
      final dir = capture(name);
      if (_cycles(name, dir)) statusChanges.add(name);
      banks += _crossCheck(dir, baseline);
    }
    for (final entry in _performance.entries) {
      profile = entry.key;
      final dir = capture(profile);
      final paired = switch (profile) {
        'pedals' => 'volback',
        'relief' => 'unmute',
        _ => null,
      };
      final recovery = paired == null ? null : capture(paired);
      final result = analyzePerformance(
        entry.value,
        dir,
        recovery: recovery,
        probe: profile == 'relief' ? inspection : null,
      );
      _require(
        result['complete'] == true &&
            result['sameFinalBank'] == true &&
            result['sameFinalPanel'] == true,
        'Incomplete recovery.',
      );
      if (result['sameFinalConfig'] != true) statusChanges.add(profile);
      if (_voices.containsKey(profile)) {
        final steps = result['steps'] as List;
        _require(
          steps.length == 2 && steps.first['ccValue'] == _voices[profile],
          'Wrong channel representative.',
        );
      }
      banks += _crossCheck(dir, baseline, end: recovery == null);
      if (recovery != null) {
        banks += _crossCheck(recovery, baseline, start: false);
      }
    }
    profile = 'detector';
    final detectors =
        root
            .listSync(followLinks: false)
            .where(
              (entry) => entry.uri.pathSegments
                  .where((s) => s.isNotEmpty)
                  .last
                  .startsWith('read-detector-'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    _require(
      detectors.isNotEmpty && detectors.every((d) => d is Directory),
      'Missing or invalid detector directory.',
    );
    final checks = [
      for (final dir in detectors) verifyDetector(dir as Directory, baseline),
    ];
    return {
      'controlCycles': _controls.values.fold<int>(0, (n, v) => n + v.length),
      'performanceChecks': _performance.length,
      'commandBankReads': banks,
      'detectors': checks,
      'modifiedBitChanged': statusChanges,
      'limit': 'Recorded exchanges only. Hashes are not signatures. No audio, physical disconnect, permission or persistence assertion.',
    };
  } catch (e) {
    final reason = e is ReplayFailure
        ? e.reason
        : 'Missing, invalid or incomplete evidence.';
    throw ReplayFailure('$profile — $reason');
  }
}

void main(List<String> args) {
  if (args.length != 3) {
    stdout.writeln(
      'dart tool/verify_commands.dart COMMAND_CAPTURE_ROOT BASELINE_PROBE RELIEF_PROBE',
    );
    if (args.length != 1 || args.first != '--help') exitCode = 64;
    return;
  }
  try {
    final result = verifyCommands(
      Directory(args[0]),
      Directory(args[1]),
      Directory(args[2]),
    );
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result));
  } on ReplayFailure catch (e) {
    stderr.writeln(e.reason);
    exitCode = 1;
  }
}
