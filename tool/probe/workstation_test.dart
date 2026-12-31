@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import '../../test/support/fake_midi_driver.dart';
import 'probe.dart';
import 'workstation.dart';

void main() {
  final route = Target.parse([
    '--input',
    'Interface',
    '--input-id',
    'A',
    '--output',
    'Interface',
    '--output-id',
    'A',
  ]);
  late FakeMidiDriver fake;
  late Directory directory;
  setUp(() {
    fake = FakeMidiDriver();
    directory = Directory.systemTemp.createTempSync('gm40-check-');
  });
  tearDown(() async {
    await fake.sources.close();
    await fake.setup.close();
    directory.deleteSync(recursive: true);
  });

  test(
    'workstation permits only panel, config and full bank queries',
    () async {
      final driver = ReadDriver(fake, route);
      for (final data in [
        [0xb0, 30, 0],
        [0xc0, 55],
        GmSysex.requestPreset(1),
        GmSysex.reportAck(true),
        GmSysex.requestBank()..[9] ^= 1,
      ]) {
        await expectLater(driver.write('A', data), throwsStateError);
      }
      await expectLater(
        driver.write('B', GmSysex.requestBank()),
        throwsStateError,
      );
      driver.seal();
      await expectLater(
        driver.write('A', GmSysex.requestConfig()),
        throwsStateError,
      );
      expect(fake.writes, isEmpty);
      await expectLater(driver.open('A'), throwsStateError);
    },
  );
  test(
    'the gate accepts only the expected order and exactly seven reads',
    () async {
      final driver = ReadDriver(fake, route);
      await expectLater(
        driver.write('A', GmSysex.requestBank()),
        throwsStateError,
      );
      for (final bytes in [
        GmSysex.requestEditBuffer(),
        GmSysex.requestConfig(),
        GmSysex.requestBank(),
        GmSysex.requestBank(),
        GmSysex.requestEditBuffer(),
        GmSysex.requestBank(),
        GmSysex.requestConfig(),
      ]) {
        await driver.write('A', bytes);
      }
      await expectLater(
        driver.write('A', GmSysex.requestConfig()),
        throwsStateError,
      );
      expect(fake.writes, hasLength(7));
    },
  );
  Map<String, dynamic> readReport() =>
      jsonDecode(File('${directory.path}/report.json').readAsStringSync())
          as Map<String, dynamic>;

  test(
    'an early connection failure produces explicitly incomplete evidence',
    () async {
      fake.broken = 'A';
      await expectLater(
        runWorkstation(directory, fake, route, Duration.zero),
        throwsA(anything),
      );
      expect(fake.writes, isEmpty);
      final report = readReport();
      expect(report['complete'], isFalse);
      expect(report['passiveUs'], isNull);
      expect(report['reads'], isEmpty);
    },
  );
  test(
    'real workstation reopens backup, closes and reopens same fake route',
    () async {
      final model = SimulatedAmp();
      fake.onWrite = (bytes) =>
          fake.sources.add((id: 'A', bytes: model.exchange(bytes)));
      await runWorkstation(directory, fake, route, Duration.zero);
      expect(fake.opened, isEmpty);
      expect(fake.writes.map((e) => e.bytes[9]), [0, 16, 1, 1, 0, 1, 16]);
      final report = readReport();
      expect(report['complete'], isTrue);
      expect(report['version'], 2);
      expect(report['faceplate'], isFalse);
      expect(
        report['passiveUs'],
        lessThanOrEqualTo(report['durationUs'] as int),
      );
      expect(report['opens'], 2);
      expect(report['reads'], ReadDriver.sequence);
      expect(
        File('${directory.path}/backup.syx').readAsBytesSync(),
        model.exchange(GmSysex.requestBank()),
      );
    },
  );
}
