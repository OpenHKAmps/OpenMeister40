// Offline only. No MIDI driver, transport, writes or network client.
// dart tool/analyze_controls.dart DIR [--details]
// Exit 0: complete, isolated changes and exact readbacks (modified flag may
// differ). Exit 2: review findings. Exit 1: malformed, incomplete or unsafe
// sequence. No exit code verifies audio, causality or untested settings.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:openmeister40/amp/midi.dart';
import 'package:openmeister40/protocol/sysex.dart';

const _allowed = {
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
  55,
  56,
  57,
  63,
  64,
};
const _switches = {55, 63, 64};
typedef _Bytes = List<int>;
typedef _Row = Map<String, Object?>;
typedef ControlEvent = ({bool tx, List<int> bytes, int number, int us});
typedef _Status = ({GmFrame panel, GmFrame config});

final class ControlError implements Exception {
  ControlError(this.reason);
  final String reason;
}

void _require(bool ok, String reason) {
  if (!ok) throw ControlError(reason);
}

bool _same(_Bytes a, _Bytes b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

_Bytes _read(Directory dir, String name, int limit) {
  final file = File.fromUri(dir.uri.resolve(name));
  _require(
    FileSystemEntity.typeSync(file.path, followLinks: false) ==
            FileSystemEntityType.file &&
        file.lengthSync() <= limit,
    'Expected a bounded regular file.',
  );
  return file.readAsBytesSync();
}

/// Shared read-only loader. Paths are fixed, messages and timing stay private.
/// Only the log digest is checked here. Each analyzer validates its own plan.
List<ControlEvent> verifiedControlEvents(Directory dir) {
  _require(
    FileSystemEntity.typeSync(dir.path, followLinks: false) ==
            FileSystemEntityType.directory &&
        dir.listSync(followLinks: false).length == 2,
    'Expected only manifest and wire log.',
  );
  final manifest = ascii.decode(_read(dir, 'SHA256SUMS', 256));
  final bytes = _read(dir, 'wire.jsonl', 8 * 1024 * 1024);
  final expected = '${sha256.convert(bytes)}  wire.jsonl';
  _require(
    manifest == expected ||
        manifest == '$expected\n' ||
        manifest == '$expected\r\n',
    'Invalid manifest or SHA-256 mismatch.',
  );
  final events = <ControlEvent>[];
  int previous = -1;
  for (final line in const LineSplitter().convert(utf8.decode(bytes))) {
    final row = jsonDecode(line);
    _require(
      row is Map<String, dynamic> &&
          row.length == 3 &&
          row['us'] is int &&
          row['us'] >= 0 &&
          row['us'] >= previous &&
          (row['dir'] == 'tx' || row['dir'] == 'rx') &&
          row['bytes'] is List,
      'Invalid event or chronology.',
    );
    previous = row['us'] as int;
    final data = row['bytes'] as List;
    _require(
      events.length < 20000 &&
          data.isNotEmpty &&
          data.length <= 4108 &&
          data.every((b) => b is int && b >= 0 && b <= 255),
      'Invalid MIDI data.',
    );
    events.add((
      tx: row['dir'] == 'tx',
      bytes: data.cast<int>(),
      number: events.length + 1,
      us: previous,
    ));
  }
  return events;
}

final class _Feedback {
  int echoes = 0;
  final native = <int>[];
}

final class _Trace {
  _Trace(this.events, this.details);
  final List<ControlEvent> events;
  final bool details;
  final unknown = <_Row>[];
  int index = 0;
  bool consistent = true;

  ControlEvent get next {
    _require(index < events.length, 'Interrupted sequence.');
    return events[index];
  }

  _Bytes _tx() {
    _require(next.tx, 'Expected outgoing command.');
    return events[index++].bytes;
  }

  // Each expected read has exactly one amplifier reply. A change may have
  // an exact echo and any number of reports from the mapped native field.
  GmFrame? _responses({
    int? command,
    int? field,
    _Bytes? sent,
    _Feedback? feedback,
  }) {
    GmFrame? reply;
    while (index < events.length && !next.tx) {
      final event = events[index++];
      final b = event.bytes;
      if (sent != null && _same(b, sent) && feedback!.echoes == 0) {
        feedback.echoes++;
        continue;
      }
      String kind;
      if (b.first == 0xf0) {
        final f = GmSysex.decode(b);
        if (f.fromAmp &&
            command != null &&
            f.command == command &&
            (command != 64 || f.isEditBuffer) &&
            reply == null) {
          reply = f;
          continue;
        }
        if (f.fromAmp &&
            f.command == 4 &&
            f.parameterId == field &&
            feedback != null) {
          feedback.native.add(f.value);
          continue;
        }
        kind = f.fromAmp ? 'unexpected report' : 'unexpected host frame';
      } else {
        final channel = AmpMessage.decode(b);
        _require(channel != null, 'Invalid MIDI channel message.');
        kind = channel is ProgramChange ? 'program change' : 'unexpected CC';
      }
      unknown.add({'event': event.number, 'kind': kind});
    }
    if (command != null) {
      _require(reply != null, 'Missing or mismatched readback.');
    }
    return reply;
  }

  GmFrame _query(_Bytes request, int response) {
    _require(_same(_tx(), request), 'Unexpected write or read order.');
    return _responses(command: response)!;
  }

  GmFrame _config() => _query(GmSysex.requestConfig(), 80);
  GmFrame _panel() => _query(GmSysex.requestEditBuffer(), 64);
  GmFrame _bank() => _query(GmSysex.requestBank(), 65);

  _Status _readback(int field, _Bytes sent, _Feedback feedback) {
    _responses(field: field, sent: sent, feedback: feedback);
    return (panel: _panel(), config: _config());
  }

  _Row _compare(
    _Status base,
    _Status current, {
    int? field,
    _Feedback? feedback,
  }) {
    final prior = base.panel.preset, now = current.panel.preset;
    final changed = [
      for (final id in prior.values.keys)
        if (prior.values[id] != now.values[id]) id,
    ];
    final opaque = [
      for (var i = 26; i <= 29; i++)
        if (prior.bytes[i] != now.bytes[i]) i,
      if ((prior.bytes[30] ^ now.bytes[30]) & 126 != 0) 30,
    ];
    final a = base.config.payload, b = current.config.payload;
    _require(a.length == b.length, 'Configuration layout changed.');
    // Only the extended candidate format has a status byte. Treat unknown
    // upper bits there as unexplained drift, never as an allowed flag.
    final status = a.length == 4 ? a[3] ^ b[3] : 0;
    final settings = [
      for (var i = 0; i < a.length; i++)
        if (i == 3 ? status & 120 != 0 : a[i] != b[i]) i,
    ];
    final address = base.panel.slot == current.panel.slot;
    final value = now.values[field];
    final reports = feedback?.native;
    final matches = reports == null || reports.isEmpty
        ? null
        : reports.last == value;
    if (!address ||
        opaque.isNotEmpty ||
        changed.any((id) => id != field) ||
        settings.isNotEmpty ||
        status & 125 != 0 ||
        matches == false) {
      consistent = false;
    }
    return {
      'changedFields': changed,
      'opaqueOffsets': opaque,
      'samePanelAddress': address,
      'settingsOffsets': settings,
      'statusXor': status & 7,
      'modifiedBitChanged': status & 2 != 0,
      'samePanel': _same(base.panel.payload, current.panel.payload),
      'sameConfig': _same(a, b),
      if (feedback != null) ...{
        'echoCount': feedback.echoes,
        'nativeCount': feedback.native.length,
        'lastNativeMatchesReadback': matches,
        if (details) ...{'nativeValues': feedback.native, 'readback': value},
      },
    };
  }

  _Row _cycle(_Status base) {
    final first = _tx();
    final cc = AmpMessage.decode(first);
    if (cc is! ControlChange || cc.channel != 1 || !_allowed.contains(cc.cc)) {
      throw ControlError('Unexpected outgoing control.');
    }
    final id = cc.cc, field = id == 26 ? 12 : id;
    final initial = base.panel.preset.values[field]!;
    final change = _Feedback();
    final mid = _readback(field, first, change);
    final value = mid.panel.preset.values[field]!;
    final back = _tx();
    final expected = _switches.contains(id)
        ? [0xb0, id, initial]
        : GmSysex.writeParameter(field, initial);
    _require(
      _same(back, expected),
      'Return command does not restore the baseline field.',
    );
    final restoration = _Feedback();
    final end = _readback(field, back, restoration);
    final returned = end.panel.preset.values[field] == initial;
    final changed = value != initial;
    // Compare documented switch sectors and seven-bit projections separately
    // from exact eight-bit observations. CC12 contains five coarse rate bits.
    final projection = switch (id) {
      55 || 63 || 64 => value == (cc.value < 64 ? 0 : 127),
      26 => value >> 6 == initial >> 6 && value & 63 == cc.value >> 1,
      _ => value >> 1 == cc.value,
    };
    if (!changed || !returned || !projection) consistent = false;
    return {
      'cc': id,
      'field': field,
      'changed': changed,
      'returned': returned,
      'matchesEditorProjection': projection,
      'change': _compare(base, mid, field: field, feedback: change),
      'return': _compare(base, end, field: field, feedback: restoration),
      if (details) ...{'requested': cc.value, 'initial': initial},
    };
  }

  _Row run() {
    final cfg = _config();
    final bank = _bank();
    _require(
      _same(bank.payload, _bank().payload),
      'Initial bank reads differ.',
    );
    final panel = _panel();
    _require(
      _same(panel.payload, _panel().payload),
      'Initial panel reads differ.',
    );
    final base = (panel: panel, config: cfg);
    final cycles = <_Row>[];
    while (!_same(next.bytes, GmSysex.requestBank())) {
      cycles.add(_cycle(base));
    }
    _require(cycles.isNotEmpty, 'No control cycle recorded.');
    final sameBank = _same(bank.payload, _bank().payload);
    final end = (panel: _panel(), config: _config());
    _require(index == events.length, 'Unexpected trailing commands.');
    final finalStatus = _compare(base, end);
    return {
      'schema': 1,
      'events': events.length,
      'cycles': cycles,
      'unknownEvents': unknown,
      'sameFinalBank': sameBank,
      'final': finalStatus,
      'consistentReadbacks': consistent && sameBank && unknown.isEmpty,
      'limits': 'Recorded transitions only. Echoes do not establish amplifier response. No audio, persistence or untested value verified.',
    };
  }
}

Map<String, Object?> analyzeControls(
  Directory directory, {
  bool details = false,
}) {
  try {
    return _Trace(verifiedControlEvents(directory), details).run();
  } on ControlError {
    rethrow;
  } catch (_) {
    throw ControlError('Unreadable capture, bad frame or invalid checksum.');
  }
}

void main(List<String> args) {
  if (args.isEmpty ||
      args.length > 2 ||
      (args.length == 2 && args[1] != '--details') ||
      args.first == '--help') {
    stdout.writeln('dart tool/analyze_controls.dart DIR [--details]');
    if (args.length != 1 || args.first != '--help') exitCode = 64;
    return;
  }
  try {
    final report = analyzeControls(
      Directory(args.first),
      details: args.length == 2,
    );
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
    if (report['consistentReadbacks'] != true) exitCode = 2;
  } on ControlError catch (e) {
    stderr.writeln(e.reason);
    exitCode = 1;
  }
}
