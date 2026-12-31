@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';

import '../tool/analyze_controls.dart';

typedef _Bytes = List<int>;

final _bank = GmSysex.reportBank(
  List.generate(128, (i) => GmPreset.fromBytes(List.filled(32, 0)..[27] = i)),
);
final _baseline = GmSysex.reportPreset(
  37,
  GmPreset.fromBytes(
    List.filled(32, 0)
      ..[26] = 91
      ..[30] = 124,
  ),
  editBuffer: true,
);
final _setup = GmSysex.reportConfig([0, 0, 0, 1]);

final class _Capture {
  final Directory root;
  _Capture(this.root) {
    exchange(GmSysex.requestConfig(), _setup);
    for (var i = 0; i < 2; i++) {
      exchange(GmSysex.requestBank(), _bank);
    }
    for (var i = 0; i < 2; i++) {
      exchange(GmSysex.requestEditBuffer(), _baseline);
    }
  }

  final rows = <Map<String, Object>>[];
  void event(String dir, _Bytes bytes) =>
      rows.add({'dir': dir, 'bytes': bytes.toList(), 'us': rows.length * 17});
  void exchange(_Bytes request, _Bytes reply) {
    event('tx', request);
    event('rx', reply);
  }

  void status(_Bytes panel, _Bytes config) {
    exchange(GmSysex.requestEditBuffer(), panel);
    exchange(GmSysex.requestConfig(), config);
  }

  void cycle(int cc, {bool echo = true, bool native = true}) {
    final field = cc == 26 ? 12 : cc;
    final toggle = {55, 63, 64}.contains(cc);
    final ccValue = toggle ? 127 : 44;
    final raw = toggle
        ? 127
        : cc == 26
        ? 22
        : 88;
    final change = [176, cc, ccValue];
    event('tx', change);
    if (echo) event('rx', change);
    if (native) {
      event('rx', GmSysex.reportParameter(field, raw - 1));
      event('rx', GmSysex.reportParameter(field, raw));
    }
    final preset = GmSysex.decode(_baseline).preset;
    final mid = GmPreset.fromValues({
      ...preset.values,
      field: raw,
    }, base: preset);
    status(GmSysex.reportPreset(37, mid, editBuffer: true), _setup);
    final back = toggle ? [176, cc, 0] : GmSysex.writeParameter(field, 0);
    event('tx', back);
    if (echo) event('rx', back);
    if (native) event('rx', GmSysex.reportParameter(field, 0));
    status(_baseline, _setup);
  }

  void finish() {
    exchange(GmSysex.requestBank(), _bank);
    status(_baseline, _setup);
  }

  File file(String name) => File.fromUri(root.uri.resolve(name));
  void save() {
    final bytes = utf8.encode(rows.map(jsonEncode).join('\n'));
    file('wire.jsonl').writeAsBytesSync(bytes);
    file('SHA256SUMS')
        .writeAsStringSync('${sha256.convert(bytes)}  wire.jsonl\n');
  }

  Map<String, Object?> analyze() {
    save();
    return analyzeControls(root);
  }
}

void main() {
  late _Capture log;
  final rejected = throwsA(isA<ControlError>());
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('private-cc-');
    addTearDown(() => dir.deleteSync(recursive: true));
    log = _Capture(dir);
  });

  test('all 17 allowed IDs, distinct echoes, native feedback and explicit private details', () {
    const ids = [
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
    ];
    for (final id in ids) {
      log.cycle(id);
    }
    log.finish();
    final result = log.analyze();
    final cycles = result['cycles'] as List;
    expect(result['consistentReadbacks'], isTrue);
    expect(cycles.map((r) => r['cc']), ids);
    expect(cycles[8]['field'], 12);
    expect(cycles[8]['change']['echoCount'], 1);
    expect(cycles[8]['change']['nativeCount'], 2);
    expect(cycles[8]['change']['lastNativeMatchesReadback'], isTrue);
    expect(cycles[8]['return']['changedFields'], isEmpty);
    final public = jsonEncode(result);
    for (final key in [
      'nativeValues',
      'requested',
      'readback"',
      'wire.jsonl',
      log.root.path,
    ]) {
      expect(public, isNot(contains(key)));
    }
    final detailed = analyzeControls(log.root, details: true)['cycles'] as List;
    expect(detailed[8]['change']['nativeValues'], [21, 22]);
    expect(detailed[8]['change']['readback'], 22);
  });

  test('panel can demonstrate a change without an echo or native event', () {
    log.cycle(29, echo: false, native: false);
    log.finish();
    final result = log.analyze();
    expect(result['consistentReadbacks'], isTrue);
    final cycle = (result['cycles'] as List).single;
    expect(cycle['change']['lastNativeMatchesReadback'], isNull);
    expect(cycle['change']['echoCount'], 0);
  });

  test('echo alone with unchanged panel cannot verify an edit', () {
    log.cycle(29, native: false);
    log.finish();
    log.rows[13]['bytes'] = _baseline;
    final result = log.analyze();
    expect(result['consistentReadbacks'], isFalse);
    expect((result['cycles'] as List).single['changed'], isFalse);
  });

  test('modified status persists independently of exact tone restoration', () {
    log.cycle(29);
    log.finish();
    final config = GmSysex.reportConfig([0, 0, 0, 3]);
    for (final i in [17, 24, 30]) {
      log.rows[i]['bytes'] = config;
    }
    final result = log.analyze();
    expect(result['consistentReadbacks'], isTrue);
    final end = result['final'] as Map;
    expect(end['statusXor'], 2);
    expect(end['modifiedBitChanged'], isTrue);
    expect(end['settingsOffsets'], isEmpty);
    expect(end['sameConfig'], isFalse);
    expect(end['samePanel'], isTrue);
  });

  test('wrong field, opaque bits, address, setup, status and bank drift remain visible', () {
    log.cycle(21);
    log.finish();
    final data = GmSysex.decode(_baseline).preset.bytes.toList()
      ..[1] = 3
      ..[26] ^= 1
      ..[30] ^= 64;
    log.rows[22]['bytes'] = GmSysex.reportPreset(
      2,
      GmPreset.fromBytes(data),
      editBuffer: true,
    );
    log.rows[26]['bytes'] = GmSysex.reportBank(
      List.filled(128, GmPreset.fromBytes(data)),
    );
    log.rows.last['bytes'] = GmSysex.reportConfig([1, 0, 0, 4]);
    final result = log.analyze();
    final back = (result['cycles'] as List).single['return'];
    expect(result['consistentReadbacks'], isFalse);
    expect(result['sameFinalBank'], isFalse);
    expect(back['changedFields'], [56]);
    expect(back['opaqueOffsets'], [26, 30]);
    expect(back['samePanelAddress'], isFalse);
    expect((result['final'] as Map)['settingsOffsets'], [0]);
    expect((result['final'] as Map)['statusXor'], 5);
  });

  test('unknown CC, program, duplicate echo and unmapped native report invalidate consistency', () {
    log.cycle(29);
    for (final msg in [
      [176, 29, 44],
      [176, 7, 123],
      [192, 44],
      GmSysex.reportParameter(56, 1),
    ]) {
      log.event('rx', msg);
    }
    log.finish();
    final result = log.analyze();
    expect(result['unknownEvents'], hasLength(4));
    expect(result['consistentReadbacks'], isFalse);
  });

  test('wrong requested level and a CC26 type change both require review', () {
    for (final id in [29, 26]) {
      final other = _Capture(log.root)
        ..cycle(id)
        ..finish();
      if (id == 29) {
        other.rows[10]['bytes'] = [176, 29, 20];
        other.rows[11]['bytes'] = [176, 29, 20];
      } else {
        final preset = GmSysex.decode(_baseline).preset;
        final mid = GmPreset.fromValues({
          ...preset.values,
          12: 86,
        }, base: preset);
        other.rows[13]['bytes'] = GmSysex.reportParameter(12, 86);
        other.rows[15]['bytes'] = GmSysex.reportPreset(
          37,
          mid,
          editBuffer: true,
        );
      }
      final result = other.analyze();
      final cycle = (result['cycles'] as List).single;
      expect(cycle['changed'], isTrue);
      expect(cycle['matchesEditorProjection'], isFalse);
      expect(result['consistentReadbacks'], isFalse);
    }
  });

  test(
    'a later good read cannot erase failed restoration of an earlier cycle',
    () {
      log
        ..cycle(29)
        ..cycle(1)
        ..finish();
      log.rows[22]['bytes'] = log.rows[15]['bytes']!;
      final result = log.analyze();
      expect((result['cycles'] as List).first['returned'], isFalse);
      expect((result['final'] as Map)['samePanel'], isTrue);
      expect(result['consistentReadbacks'], isFalse);
    },
  );

  test('native disagreement is independent of panel readback', () {
    log.cycle(29);
    log.finish();
    log.rows[13]['bytes'] = GmSysex.reportParameter(29, 89);
    final result = log.analyze();
    expect(result['consistentReadbacks'], isFalse);
    final cycle = (result['cycles'] as List).single;
    expect(cycle['change']['lastNativeMatchesReadback'], isFalse);
    expect(cycle['changed'], isTrue);
  });

  test(
    'unexpected outbound traffic and mismatched restoration always fail closed',
    () {
      log.cycle(29);
      log.finish();
      for (final invalid in [
        [176, 30, 0],
        [176, 7, 127],
        [177, 29, 44],
        [192, 127],
        GmSysex.writeParameter(29, 88),
        GmSysex.writeEditBuffer(GmSysex.decode(_baseline).preset),
      ]) {
        log.rows[10]['bytes'] = invalid;
        expect(log.analyze, rejected);
      }
      log.rows[10]['bytes'] = [176, 29, 44];
      log.rows[18]['bytes'] = GmSysex.writeParameter(29, 1);
      expect(log.analyze, rejected);
    },
  );

  test('every prefix is incomplete, malformed events and trailing writes are rejected', () {
    log.cycle(64);
    log.finish();
    final saved = log.rows.toList();
    for (var length = 0; length < saved.length; length++) {
      log.rows
        ..clear()
        ..addAll(saved.take(length));
      expect(log.analyze, rejected);
    }
    log.rows
      ..clear()
      ..addAll(saved);
    log.event('tx', [176, 55, 0]);
    expect(log.analyze, rejected);
    log.rows.removeLast();
    log.rows.last['us'] = 1;
    expect(log.analyze, rejected);
  });

  test('valid outer hash cannot hide damaged SysEx, duplicate baselines must match', () {
    log.cycle(29);
    log.finish();
    final b = log.rows[3]['bytes'] as List<int>;
    b[99] ^= 1;
    expect(log.analyze, rejected);
    b[100] ^= 1;
    expect(log.analyze, rejected);
  });

  test('manifest integrity, exact inventory and path restrictions', () {
    log.cycle(1);
    log.finish();
    log.save();
    final manifest = log.file('SHA256SUMS');
    final line = manifest.readAsStringSync();
    void verify() => analyzeControls(log.root);
    for (final text in [
      '',
      line + line,
      line.replaceAll('wire.jsonl', '../wire.jsonl'),
    ]) {
      manifest.writeAsStringSync(text);
      expect(verify, rejected);
    }
    manifest.writeAsStringSync(line);
    log.file('wire.jsonl').writeAsStringSync(' ', mode: FileMode.append);
    expect(verify, rejected);
    log.save();
    log.file('extra').writeAsStringSync('private');
    expect(verify, rejected);
    log.file('extra').deleteSync();
    manifest.deleteSync();
    expect(verify, rejected);
  });
}
