@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/wmi.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import '../../test/support/fake_midi_driver.dart';
import '../research_root.dart';
import 'probe.dart';

void main() {
  test('research root defaults locally and accepts an external directory', () {
    expect(researchRoot(environment: const {}).path, '.research');
    expect(
      researchRoot(environment: const {'OPENMEISTER_RESEARCH': ''}).path,
      '.research',
    );
    final root = Directory.systemTemp.createTempSync('private evidence ');
    addTearDown(() => root.deleteSync(recursive: true));
    final selected = researchRoot(
      environment: {'OPENMEISTER_RESEARCH': root.path},
    );
    expect(selected.path, root.path);
    expect(root.listSync(), isEmpty);
  });

  final options = [
    '--input',
    'Controller',
    '--input-id',
    'B',
    '--output',
    'Return',
    '--output-id',
    'C',
  ];
  late Directory directory;
  late Probe probe;
  late FakeMidiDriver driver;
  late SimulatedAmp model;
  final route = Target.parse(options);
  setUp(() {
    driver = FakeMidiDriver();
    model = SimulatedAmp();
    directory = Directory.systemTemp.createTempSync('probe-test-');
    probe = Probe(
      directory,
      route.options,
      timeout: const Duration(milliseconds: 50),
    );
  });
  tearDown(() async {
    await driver.sources.close();
    await driver.setup.close();
    directory.deleteSync(recursive: true);
  });

  File file(String name) => File.fromUri(directory.uri.resolve(name));
  void respond(List<int> bytes, {String id = 'B'}) =>
      driver.sources.add((id: id, bytes: bytes));

  test('requires paired names and IDs or one explicit wireless host', () {
    for (final invalid in <List<String>>[
      [],
      ['--list', '--input'],
      options.sublist(0, 6),
      [...options, '--input', 'Controller'],
      [...options, '--wmi-host', 'localhost'],
      ['--wmi-host', ''],
      ['--wmi-host', 'localhost', '--wmi-port', '65536'],
    ]) {
      expect(() => Target.parse(invalid), throwsFormatException);
    }
    expect(Target.parse(['--wmi-host', 'example.invalid']).port, 1470);
  });

  test('mismatched port names abort before opening or sending', () async {
    driver.names['B'] = 'Changed';
    await expectLater(probe.runNative(driver, route), throwsStateError);
    expect(driver.closes, isEmpty);
    expect(driver.writes, isEmpty);
  });

  test(
    'preserves exact requests and both banks, with hashes and timings',
    () async {
      driver.onWrite = (request) {
        respond(request);
        respond(model.exchange(request));
      };
      await probe.runNative(driver, route);
      probe.finish();
      expect(probe.complete, isTrue);
      expect(driver.writes.map((entry) => entry.id).toSet(), {'C'});
      expect(driver.writes.map((entry) => entry.bytes), [
        GmSysex.requestConfig(),
        GmSysex.requestEditBuffer(),
        GmSysex.requestBank(),
        GmSysex.requestBank(),
      ]);
      expect(driver.opened, isEmpty);
      final bank = model.exchange(GmSysex.requestBank());
      for (final name in ['bank1.syx', 'bank2.syx']) {
        expect(file(name).readAsBytesSync(), bank);
      }
      final report = jsonDecode(file('report.json').readAsStringSync()) as Map;
      expect(report['identicalBanks'], isTrue);
      expect(report['events'], hasLength(12));
      for (final event in report['events'] as List) {
        if (event['kind'] == 'reply') {
          expect(event['sinceRequestUs'], isNonNegative);
        }
      }
      for (final line in file('SHA256SUMS').readAsLinesSync()) {
        final [expected, name] = line.split('  ');
        expect(
          sha256.convert(file(name).readAsBytesSync()).toString(),
          expected,
        );
      }
      expect(probe.finish, throwsStateError);
    },
  );

  test(
    'unrelated input, echoes and bad checksums cannot satisfy a request',
    () async {
      driver.onWrite = (request) {
        respond(model.exchange(request), id: 'A');
        respond(request);
        if (request[9] == 0x10) return;
        final frame = model.exchange(request).toList();
        if (request[9] == 0) frame[18] ^= 1;
        respond(frame);
      };
      await probe.runNative(driver, route);
      probe.finish();
      expect(probe.complete, isFalse);
      expect(probe.summary['steps'], {
        'config': 'missing',
        'panel': 'missing with malformed input',
        'bank1': 'received',
        'bank2': 'received',
      });
      expect(driver.writes, hasLength(4));
    },
  );

  test('preserves differing bank replies and reports mismatch', () async {
    driver.onWrite = (request) {
      if (driver.writes.length == 4) {
        model.exchange([0xb0, 56, 80]);
        model.store(0);
      }
      respond(model.exchange(request));
    };
    await probe.runNative(driver, route);
    probe.finish();
    expect(probe.complete, isFalse);
    expect(probe.summary['identicalBanks'], isFalse);
    expect(
      file('bank1.syx').readAsBytesSync(),
      isNot(file('bank2.syx').readAsBytesSync()),
    );
  });

  test(
    'single valid bank and one missing are never classified as a match',
    () async {
      driver.onWrite = (request) {
        if (driver.writes.length == 3) return;
        respond(model.exchange(request));
      };
      await probe.runNative(driver, route);
      probe.finish();
      expect(probe.complete, isFalse);
      expect(probe.summary['identicalBanks'], isNull);
      expect(file('bank1.syx').existsSync(), isFalse);
      expect(file('bank2.syx').existsSync(), isTrue);
    },
  );

  test('synthetic WMI fragmentation works without opening sockets', () async {
    final input = StreamController<List<int>>.broadcast(sync: true);
    final parser = WmiDecoder();
    await probe.run(input.stream.expand(parser.add), (request) async {
      final response = model.exchange(request);
      for (var offset = 0; offset < response.length; offset += 11) {
        input.add(response.skip(offset).take(11).toList());
      }
    });
    await input.close();
    probe.finish();
    expect(probe.complete, isTrue);
  });

  test('send failure stops dispatch before a second command', () async {
    driver.onWrite = (request) => throw StateError('driver failed');
    await expectLater(probe.runNative(driver, route), throwsStateError);
    probe.finish();
    expect(driver.writes, hasLength(1));
    expect(probe.complete, isFalse);
    expect(probe.summary['failure'], contains('driver failed'));
  });

  if (const bool.fromEnvironment('PROBE_FIXTURE')) {
    test('save private synthetic capture for offline analysis', () async {
      final destination = newProbeCapture('synthetic-');
      final synthetic = Probe(destination, {
        'synthetic': 'in-memory-fake-driver',
      });
      driver.onWrite = (request) {
        respond(request);
        respond(model.exchange(request));
      };
      await synthetic.runNative(driver, route);
      synthetic.finish();
      expect(synthetic.complete, isTrue);
      stdout.writeln('Synthetic capture in ${destination.path}');
    });
  }
}
