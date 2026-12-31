@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import '../tool/analyze_probe.dart' as analyzer;
import '../tool/probe/probe.dart';

void main() {
  late Directory capture;
  late Probe probe;
  setUp(() {
    capture = Directory.systemTemp.createTempSync('openmeister40-analysis-');
    addTearDown(() => capture.deleteSync(recursive: true));
    probe = Probe(capture, {
      'synthetic': 'PRIVATE ROUTE',
    }, timeout: const Duration(milliseconds: 20));
  });
  File file(String name) => File.fromUri(capture.uri.resolve(name));
  analyzer.ProbeAnalysis read() => analyzer.analyzeProbe(capture);
  final invalid = throwsA(isA<analyzer.ProbeError>());
  Future<void> record({bool change = false, bool drop = false}) async {
    final amp = SimulatedAmp();
    final stream = StreamController<List<int>>.broadcast(sync: true);
    var count = 0;
    await probe.run(stream.stream, (bytes) async {
      count++;
      stream.add(bytes);
      if (count == 2) {
        stream.add(GmSysex.reportParameter(56, 44));
        stream.add(GmSysex.reportParameter(56, 44)..[13] ^= 1);
      }
      final response = amp.exchange(bytes);
      if (count == 4 && drop) return;
      if (count == 4 && change) {
        final bank = GmSysex.decode(response).bank.toList();
        bank[0] = GmPreset.fromBytes(
          bank[0].bytes.toList()
            ..[1] ^= 1
            ..[26] ^= 3
            ..[30] ^= 65
            ..[31] ^= 4,
        );
        bank[127] = GmPreset.fromBytes(bank[127].bytes.toList()..[29] ^= 3);
        stream.add(GmSysex.reportBank(bank));
      } else {
        stream.add(response);
      }
    });
    await stream.close();
    probe.finish();
  }

  test(
    'rehearsal receives immutable verified replies without raw echoes',
    () async {
      await record();
      final frames = analyzer.verifiedProbeReplies(capture);
      expect(frames.keys, ['config', 'panel', 'bank1', 'bank2']);
      expect(frames['bank1'], file('bank1.syx').readAsBytesSync());
      expect(() => frames['bank1']![0] = 1, throwsUnsupportedError);
      expect(frames.clear, throwsUnsupportedError);
    },
  );

  for (final missing in [false, true]) {
    test(
      'rehearsal rejects a ${missing ? "missing" : "changed"} bank',
      () async {
        await record(change: !missing, drop: missing);
        expect(() => analyzer.verifiedProbeReplies(capture), invalid);
      },
    );
  }

  // Recompute the outer checksum to distinguish semantic validation from
  // detection of changed bytes in an existing capture.
  void amend(void Function(Map<String, dynamic>) mutate) {
    final report = file('report.json');
    final body = jsonDecode(report.readAsStringSync()) as Map<String, dynamic>;
    mutate(body);
    report.writeAsStringSync(jsonEncode(body));
    final manifest = file('SHA256SUMS');
    manifest.writeAsStringSync(
      manifest.readAsStringSync().replaceFirst(
        RegExp(r'[a-f0-9]{64}  report\.json'),
        '${sha256.convert(report.readAsBytesSync())}  report.json',
      ),
    );
  }

  test(
    'actual probe output classified and redacted, including unrelated frames',
    () async {
      await record();
      final summary = read();
      expect(summary.complete, isTrue);
      expect(summary.report['verifiedFiles'], 15);
      expect(summary.report['declaredSynthetic'], isTrue);
      expect(summary.report['identicalBanks'], isTrue);
      expect(summary.report['slotChanges'], isEmpty);
      final panel = (summary.report['steps'] as Map)['panel'];
      expect(panel['invalid'], 1);
      expect(panel['unrelated'], 1);
      expect(panel['echo'], 1);
      expect(panel['replyUs'], isNonNegative);
      final data = jsonEncode(summary.report);
      for (final excluded in [
        'PRIVATE ROUTE',
        'startUtc',
        'runtime',
        'revision',
        'sha256',
        '.syx',
        'target',
      ]) {
        expect(data, isNot(contains(excluded)));
      }
    },
  );

  test(
    'single bank cannot be a comparison and errors remain private',
    () async {
      await record(drop: true);
      final summary = read();
      expect(summary.complete, isFalse);
      expect(summary.report['bankReplies'], 1);
      expect(summary.report['identicalBanks'], isNull);
      expect(summary.report['slotChanges'], isNull);
      amend((body) => body['failure'] = 'PRIVATE SOCKET');
      expect(jsonEncode(read().report), isNot(contains('PRIVATE SOCKET')));
    },
  );

  test(
    'distinguishes packed controls and reserved bytes without exposing values',
    () async {
      await record(change: true);
      final summary = read();
      expect(summary.complete, isFalse);
      expect(summary.report['identicalBanks'], isFalse);
      expect(summary.report['slotChanges'], [
        {
          'slot': 1,
          'controllers': [56, 63, 64],
          'reservedOffsets': [26, 30],
        },
        {
          'slot': 128,
          'controllers': <int>[],
          'reservedOffsets': [29],
        },
      ]);
      expect(summary.details, hasLength(6));
      expect(summary.details.first, contains('controller 56:'));
      expect(jsonEncode(summary.report), isNot(contains(' -> ')));
    },
  );

  test(
    'rejects changed frame, extra file and duplicate manifest entry',
    () async {
      await record();
      final extra = file('extra.syx')..writeAsBytesSync([1]);
      expect(read, invalid);
      extra.deleteSync();
      final frame = file('panel.syx');
      final original = frame.readAsBytesSync();
      frame.writeAsBytesSync([1]);
      expect(read, invalid);
      frame.writeAsBytesSync(original);
      final manifest = file('SHA256SUMS');
      manifest.writeAsStringSync(
        manifest.readAsStringSync(),
        mode: FileMode.append,
      );
      expect(read, invalid);
    },
  );

  test('rejects traversal and links before opening a frame', () async {
    await record();
    final manifest = file('SHA256SUMS');
    final original = manifest.readAsStringSync();
    manifest.writeAsStringSync(
      original.replaceFirst('bank2.syx', '../bank2.syx'),
    );
    expect(read, invalid);
    manifest.writeAsStringSync(original);
    file('bank2.syx').deleteSync();
    Link(file('bank2.syx').path).createSync('bank1.syx');
    expect(read, invalid);
  }, skip: Platform.isWindows);

  for (final field in [
    'complete',
    'identicalBanks',
    'kind',
    'sinceRequestUs',
    'sha256',
    'steps',
  ]) {
    test(
      'rejects internally inconsistent $field even with fresh report digest',
      () async {
        await record();
        amend((body) {
          switch (field) {
            case 'complete' || 'identicalBanks':
              body[field] = false;
            case 'kind':
              body['events'][1]['kind'] = 'reply';
            case 'sinceRequestUs':
              body['events'][1]['sinceRequestUs'] = -1;
            case 'sha256':
              body['sha256']['panel.syx'] = 'invalid';
            case 'steps':
              body['steps']['bank1'] = 'missing';
          }
        });
        expect(read, invalid);
      },
    );
  }

  test(
    'sealed failure before discovery is incomplete without any reply data',
    () {
      probe.finish(error: StateError('PRIVATE'));
      final result = read();
      expect(result.complete, isFalse);
      expect(result.report['probeFailed'], isTrue);
      expect(result.report['verifiedFiles'], 1);
      expect(result.report['bankReplies'], 0);
      expect(jsonEncode(result.report), isNot(contains('PRIVATE')));
    },
  );
}
