@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';

import '../tool/analyze_controls.dart' show ControlError;
import '../tool/analyze_performance.dart';
import '../tool/probe/probe.dart' show Probe;

typedef _Bytes = List<int>;

final bank = GmSysex.reportBank(
  List.generate(128, (i) => GmPreset.fromBytes(List.filled(32, 0)..[26] = i)),
);
List<int> config({int mask = 0, int status = 1}) =>
    GmSysex.reportConfig([0, mask, 36, status]);
List<int> tone({
  int volume = 103,
  int gain = 125,
  int channel = 0,
  int offset = 0,
  int extra = 0,
}) {
  final bytes = List.filled(32, 0)
    ..[0] = gain >> 7
    ..[1] = gain & 127
    ..[7] = volume
    ..[26] = 65
    ..[30] = 124
    ..[31] = channel;
  if (channel != 0) {
    bytes.setRange(0, 14, [
      for (var i = 0; i < 7; i++) ...[1, 11 * i],
    ]);
    bytes[31] |= 4;
  }
  bytes[offset] ^= extra;
  return GmSysex.reportPreset(6, GmPreset.fromBytes(bytes), editBuffer: true);
}

final class _Log {
  _Log(this.dir, {int volume = 103}) {
    query(GmSysex.requestConfig(), config());
    for (var i = 0; i < 2; i++) {
      query(GmSysex.requestBank(), bank);
    }
    for (var i = 0; i < 2; i++) {
      query(GmSysex.requestEditBuffer(), tone(volume: volume));
    }
  }
  final Directory dir;
  final events = <Map<String, Object>>[];
  void add(String direction, _Bytes bytes) {
    events.add({
      'us': events.length * 100,
      'dir': direction,
      'bytes': bytes.toList(),
    });
  }

  void query(_Bytes request, _Bytes reply) {
    add('tx', request);
    add('rx', reply);
  }

  void state(_Bytes panel, _Bytes setup) {
    query(GmSysex.requestEditBuffer(), panel);
    query(GmSysex.requestConfig(), setup);
  }

  void control(int cc, int value, _Bytes report, _Bytes panel, _Bytes setup) {
    final wire = [176, cc, value];
    query(wire, wire);
    add('rx', report);
    state(panel, setup);
  }

  void baseline(_Bytes panel, _Bytes setup) {
    events[1]['bytes'] = setup;
    for (final i in [7, 9]) {
      events[i]['bytes'] = panel;
    }
  }

  void switches(int id, int mask) {
    for (final changed in [true, false]) {
      final value = changed == (id == 9) ? 127 : 0;
      control(
        id,
        value,
        GmSysex.reportParameter(id, value),
        tone(),
        config(mask: changed ? mask : 0),
      );
    }
  }

  void pedal(bool gain) {
    for (final v in [126, 127]) {
      final raw = gain ? v + 4 : 102;
      control(
        gain ? 20 : 7,
        v,
        GmSysex.reportParameter(gain ? 56 : 57, raw),
        gain ? tone(gain: raw) : tone(volume: raw),
        config(),
      );
    }
  }

  void recover(bool gain) {
    if (!gain) query(GmSysex.requestEditBuffer(), tone(volume: 102));
    final field = gain ? 56 : 57, raw = gain ? 125 : 103;
    query(
      GmSysex.writeParameter(field, raw),
      GmSysex.reportParameter(field, raw),
    );
    state(tone(), config());
  }

  void voice(int channel, {int offset = 0, int extra = 0}) {
    final changed = tone(channel: channel, offset: offset, extra: extra);
    control(31, 42 * channel, changed, changed, config(status: 3));
    control(31, 0, tone(), tone(), config());
  }

  void finish() {
    query(GmSysex.requestBank(), bank);
    state(tone(), config());
  }

  void save() {
    final bytes = utf8.encode(events.map(jsonEncode).join('\n'));
    File.fromUri(dir.uri.resolve('wire.jsonl')).writeAsBytesSync(bytes);
    File.fromUri(dir.uri.resolve('SHA256SUMS'))
        .writeAsStringSync('${sha256.convert(bytes)}  wire.jsonl\n');
  }
}

void main() {
  late _Log log;
  late Directory recovery;
  setUp(() {
    final root = Directory.systemTemp.createTempSync('fake-performance-');
    addTearDown(() => root.deleteSync(recursive: true));
    log = _Log(root.createTempSync());
    recovery = root.createTempSync();
  });
  final rejected = throwsA(isA<ControlError>());
  Map<String, Object?> run(
    String profile, {
    bool pair = false,
    bool details = false,
  }) {
    log.save();
    return analyzePerformance(
      profile,
      log.dir,
      recovery: pair ? recovery : null,
      details: details,
    );
  }

  test('all four independent long masks and return polarity', () {
    log
      ..switches(54, 8)
      ..switches(53, 4)
      ..switches(52, 2)
      ..finish();
    final result = run('bypass');
    expect((result['steps'] as List).map((e) => e['configByte1']), [
      8,
      0,
      4,
      0,
      2,
      0,
    ]);
    expect(result['sameFinalPanel'], isTrue);
    log.events[16]['bytes'] = config(mask: 4);
    expect(() => run('bypass'), rejected);
    log = _Log(log.dir)
      ..switches(9, 1)
      ..finish();
    expect(run('mute')['complete'], isTrue);
    log.events[10]['bytes'] = [176, 9, 0];
    expect(() => run('mute'), rejected);
  });

  test(
    'volume prefix cannot attest a final bank; exact linked recovery can',
    () {
      log.pedal(false);
      final partial = run('volume');
      expect(partial['complete'], isFalse);
      expect(partial['sameFinalBank'], isNull);
      final linked = _Log(recovery, volume: 102)
        ..recover(false)
        ..finish()
        ..save();
      final result = run('volume', pair: true);
      expect(result['sameFinalBank'], isTrue);
      expect(result['sameFinalPanel'], isTrue);
      expect(jsonEncode(result), isNot(contains('103')));
      expect(
        (run('volume', pair: true, details: true)['steps'] as List)
            .first['native'],
        102,
      );
      linked.events[12]['bytes'] = GmSysex.writeParameter(57, 102);
      linked.save();
      expect(() => run('volume', pair: true), rejected);
    },
  );

  test(
    'reject separate recovery with different bank or different current panel',
    () {
      log.pedal(false);
      _Log(recovery, volume: 101)
        ..recover(false)
        ..finish()
        ..save();
      expect(() => run('volume', pair: true), rejected);
      final other = GmSysex.reportBank(
        List.filled(128, GmSysex.decode(tone()).preset),
      );
      final linked = _Log(recovery, volume: 102)
        ..recover(false)
        ..finish();
      for (final i in [3, 5, 19]) {
        linked.events[i]['bytes'] = other;
      }
      linked.save();
      expect(() => run('volume', pair: true), rejected);
    },
  );

  test(
    'gain reports and native reset require matching field and entire record',
    () {
      log
        ..pedal(true)
        ..recover(true)
        ..finish();
      expect(run('gain')['complete'], isTrue);
      for (final i in [12, 15, 25, 27]) {
        final original = log.events[i]['bytes']!;
        log.events[i]['bytes'] = i == 12 || i == 25
            ? GmSysex.reportParameter(57, 130)
            : tone(gain: 130, offset: 30, extra: 2);
        expect(() => run('gain'), rejected);
        log.events[i]['bytes'] = original;
      }
    },
  );

  test('all voice representatives, native panel, seven pairs, boost and modified flag', () {
    log
      ..voice(1)
      ..voice(2)
      ..voice(3)
      ..finish();
    final result = run('voice');
    expect(result['sameFinalConfig'], isTrue);
    final steps = result['steps'] as List;
    expect(steps.map((e) => e['ccValue']), [42, 0, 84, 0, 126, 0]);
    expect(steps.first['changedFields'], [56, 21, 22, 57, 23, 24, 25, 31, 64]);
    expect(steps.first['statusXor'], 2);
    log.events[12]['bytes'] = tone();
    expect(() => run('voice'), rejected);
  });

  test('only modified status can persist after returning to original tone', () {
    log
      ..voice(1)
      ..finish();
    for (final i in [23, 29]) {
      log.events[i]['bytes'] = config(status: 3);
    }
    final result = run('voice');
    expect(result['sameFinalPanel'], isTrue);
    expect(result['sameFinalConfig'], isFalse);
    expect(result['finalStatusXor'], 2);
    log.events[16]['bytes'] = config(status: 5);
    expect(() => run('voice'), rejected);
  });

  test('even consistent voice readbacks cannot alter shared, opaque, loop or power fields', () {
    for (final (offset, extra) in [
      (15, 1),
      (26, 1),
      (30, 2),
      (31, 8),
      (31, 16),
    ]) {
      log = _Log(log.dir)
        ..voice(1, offset: offset, extra: extra)
        ..finish();
      expect(() => run('voice'), rejected);
    }
  });

  test('reject extra writes, output echoes alone, corrupt frames, missing replies and bad manifest', () {
    log
      ..switches(9, 1)
      ..finish();
    log.add('tx', [192, 7]);
    expect(() => run('mute'), rejected);
    log.events.removeLast();
    final original = log.events[12]['bytes']!;
    log.events[12]['bytes'] = [176, 9, 127];
    expect(() => run('mute'), rejected);
    log.events[12]['bytes'] = (original as List<int>).toList()..[13] ^= 1;
    expect(() => run('mute'), rejected);
    log.events[12]['bytes'] = original;
    log.save();
    File.fromUri(log.dir.uri.resolve('wire.jsonl'))
        .writeAsStringSync(' ', mode: FileMode.append);
    expect(() => analyzePerformance('mute', log.dir), rejected);
    log.events.removeLast();
    expect(() => run('mute'), rejected);
  });

  test('identity accepts one exact GM40 member and printable 1.16 reply', () {
    const response = [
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
    log
      ..query([240, 126, 127, 6, 1, 247], response)
      ..finish();
    expect((run('identity')['steps'] as List).single['firmware'], '1.16');
    for (final index in [10, 15]) {
      log.events[11]['bytes'] = response.toList()..[index] ^= 1;
      expect(() => run('identity'), rejected);
    }
  });

  for (final plan in {'receiver': 17, 'omni': 0}.entries) {
    test('${plan.key} preserves modes and requires both status checks', () {
      final original = GmSysex.reportConfig([16, 0, 36, 3]);
      log.baseline(tone(), original);
      for (final route in [plan.value, 16]) {
        final desired = GmSysex.reportConfig([route, 0, 36, 3]);
        log.add('tx', GmSysex.configFrame([route, 0, 36, 0], fromAmp: false));
        log.query(GmSysex.requestConfig(), desired);
        log.state(tone(), desired);
      }
      log.query(GmSysex.requestBank(), bank);
      log.state(tone(), original);
      expect(run(plan.key)['sameFinalConfig'], isTrue);
      for (final i in [10, 12, 16, 19, 23]) {
        final before = log.events[i]['bytes']!;
        log.events[i]['bytes'] = GmSysex.configFrame([
          i < 17 ? plan.value : 16,
          0,
          32,
          i == 10 ? 0 : 3,
        ], fromAmp: i != 10);
        expect(() => run(plan.key), rejected);
        log.events[i]['bytes'] = before;
      }
    });
  }

  test('checked mute consumes overlapping request, echo and distinct native report', () {
    for (final value in [127, 0]) {
      final cc = [176, 9, value];
      final cfg = config(mask: value == 127 ? 1 : 0);
      log
        ..add('tx', cc)
        ..add('tx', GmSysex.requestConfig())
        ..add('rx', cc)
        ..add('rx', GmSysex.reportParameter(9, value))
        ..add('rx', cfg)
        ..state(tone(), cfg);
    }
    log.finish();
    expect((run('checkedmute')['steps'] as List).map((e) => e['mute']), [
      true,
      false,
    ]);
    log.events[14]['bytes'] = config(mask: 8);
    expect(() => run('checkedmute'), rejected);
    log.events[14]['bytes'] = config(mask: 1);
    log.events.removeAt(13);
    expect(() => run('checkedmute'), rejected);
  });

  test(
    'mute inspection requires exact linkage across the probe and recovery',
    () async {
      final clean = tone(volume: 100), crunch = tone(channel: 1);
      final on = config(mask: 1, status: 3), off = config(status: 3);
      final onAfter = config(mask: 1);
      log.baseline(clean, off);
      void mute() {
        log
          ..query([176, 9, 127], [176, 9, 127])
          ..add('rx', GmSysex.reportParameter(9, 127))
          ..query(GmSysex.requestConfig(), on)
          ..query(GmSysex.requestEditBuffer(), clean);
      }

      mute();
      log.control(
        57,
        49,
        GmSysex.reportParameter(57, 98),
        tone(volume: 98),
        on,
      );
      log
        ..query(GmSysex.writeParameter(57, 100), GmSysex.reportParameter(9, 0))
        ..add('rx', GmSysex.reportParameter(57, 100))
        ..state(clean, off);
      mute();
      log
        ..query([176, 31, 42], [176, 31, 42])
        ..add('rx', crunch)
        ..save();
      final folder = log.dir.parent.createTempSync();
      final probe = Probe(folder, {'synthetic': 'anonymous'});
      final stream = StreamController<List<int>>.broadcast(sync: true);
      await probe.run(stream.stream, (bytes) async {
        stream.add(switch (bytes[9]) {
          0 => crunch,
          1 => bank,
          _ => onAfter,
        });
      });
      await stream.close();
      probe.finish();
      final back = _Log(recovery)
        ..baseline(crunch, onAfter)
        ..control(31, 0, clean, clean, onAfter)
        ..control(9, 0, GmSysex.reportParameter(9, 0), clean, config())
        ..query(GmSysex.requestBank(), bank)
        ..state(clean, config())
        ..save();
      Map<String, Object?> inspect() => analyzePerformance(
        'relief',
        log.dir,
        probe: folder,
        recovery: recovery,
      );
      final result = inspect();
      expect(result['finalStatusXor'], 2);
      expect((result['steps'] as List).first['mutedAtInspection'], isTrue);
      expect((result['steps'] as List).last['mutedAfterClean'], isTrue);
      expect(() => run('relief'), rejected);
      for (final i in [1, 16, 23]) {
        final saved = back.events[i]['bytes']!;
        back.events[i]['bytes'] = i == 23 ? onAfter : config();
        back.save();
        expect(inspect, rejected);
        back.events[i]['bytes'] = saved;
      }
      back.save();
      File.fromUri(folder.uri.resolve('panel.syx')).writeAsBytesSync(clean);
      expect(inspect, rejected);
    },
  );

  test('audition verifies burst, echoes, native reports and exact low-bit restoration', () {
    final source = GmSysex.decode(tone()).preset;
    final original = GmPreset.fromValues({
      ...source.values,
      22: 13,
      23: 17,
      29: 41,
    }, base: source);
    final changed = GmPreset.fromValues({
      ...original.values,
      22: 12,
      23: 16,
      29: 38,
    }, base: original);
    List<int> panel(GmPreset p) => GmSysex.reportPreset(6, p, editBuffer: true);
    log.baseline(panel(original), config());
    const plan = {
      31: 0,
      57: 51,
      56: 62,
      64: 0,
      21: 0,
      22: 6,
      23: 8,
      12: 0,
      26: 0,
      1: 0,
      4: 0,
      27: 0,
      28: 0,
      29: 19,
      52: 127,
      53: 127,
      54: 127,
      55: 0,
      63: 0,
    };
    for (final dir in ['tx', 'rx']) {
      for (final entry in plan.entries) {
        log.add(dir, [176, entry.key, entry.value]);
      }
      if (dir == 'tx') log.add('tx', GmSysex.requestEditBuffer());
    }
    log.add('rx', panel(changed));
    for (final id in [28, 4, 27, 1, 12, 56, 21, 22, 57, 23, 29]) {
      log.add('rx', GmSysex.reportParameter(id, changed.values[id]!));
    }
    log.state(panel(changed), config());
    for (final id in [22, 23, 29]) {
      final val = original.values[id]!;
      log.query(
        GmSysex.writeParameter(id, val),
        GmSysex.reportParameter(id, val),
      );
    }
    log
      ..query(GmSysex.requestEditBuffer(), panel(original))
      ..query(GmSysex.requestBank(), bank)
      ..state(panel(original), config());
    final step = (run('audition')['steps'] as List).single;
    expect(step['echoCount'], 19);
    expect(step['nativeCount'], 11);
    for (final i in [12, 30, 53, 65, 72]) {
      final saved = log.events[i]['bytes']!;
      log.events[i]['bytes'] = i == 72 ? panel(changed) : [176, 30, 0];
      expect(() => run('audition'), rejected);
      log.events[i]['bytes'] = saved;
    }
  });
}
