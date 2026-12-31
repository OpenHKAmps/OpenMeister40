@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import '../../test/support/fake_midi_driver.dart';
import 'probe.dart';
import 'slots.dart';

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
  late FakeMidiDriver driver;
  late Directory root;
  late SimulatedAmp amp;
  setUp(() {
    root = Directory.systemTemp.createTempSync('slots-');
    driver = FakeMidiDriver();
    amp = SimulatedAmp();
    driver.onWrite = (request) =>
        driver.sources.add((id: 'A', bytes: amp.exchange(request)));
  });
  tearDown(() async {
    expect(driver.opened, isEmpty);
    expect(
      driver.writes.every((msg) => GmSysex.isReadRequest(msg.bytes)),
      isTrue,
    );
    await driver.sources.close();
    await driver.setup.close();
    root.deleteSync(recursive: true);
  });
  Future<void> run() => inspectSlots(root, driver, route, gap: Duration.zero);
  test('checks each stored slot by address without selecting it', () async {
    await run();
    final trace = jsonDecode(
      File('${root.path}/slots.json').readAsStringSync(),
    );
    expect(trace['matched'], 128);
    expect(trace['complete'], true);
    final frames = driver.writes.map((e) => GmSysex.decode(e.bytes));
    final slots = frames
        .where((e) => e.command == 0 && !e.isEditBuffer)
        .map((e) => e.slot);
    expect(slots, unorderedEquals(List.generate(128, (i) => i)));
    expect(driver.writes.length, 136);
  });
  test('wrong address stops before requesting another slot', () async {
    driver.onWrite = (request) {
      final reply = driver.writes.length == 4
          ? amp.exchange(GmSysex.requestPreset(0))
          : amp.exchange(request);
      driver.sources.add((id: 'A', bytes: reply));
    };
    await expectLater(run(), throwsStateError);
    expect(driver.writes.length, 4);
  });
  test('topology changes abort pending read without retry', () async {
    driver.onWrite = (_) => driver.setup.add(null);
    await expectLater(run(), throwsStateError);
    expect(driver.writes.length, 1);
  });
}
