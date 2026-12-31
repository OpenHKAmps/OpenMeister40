import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/live_controllers.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/ui/connection.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_midi_driver.dart';

void main() {
  late FakeMidiDriver driver;
  late MidiTransport transport;
  setUp(() {
    driver = FakeMidiDriver();
    transport = MidiTransport(driver: driver);
  });
  tearDown(() async {
    transport.dispose();
    await driver.sources.close();
    await driver.setup.close();
  });

  test('full duplex opens once, explicit route filters unrelated sources and never echoes', () async {
    await transport.refresh();
    expect(driver.opened, isEmpty);
    await transport.connect('A', 'A');
    expect(transport.connected, isTrue);
    expect(driver.opened, {'A'});
    final messages = <List<int>>[];
    transport.messages.listen(messages.add);
    driver.sources.add((id: 'B', bytes: [0xb0, 56, 100]));
    driver.sources.add((id: 'A', bytes: [0xc1, 74]));
    expect(messages, [
      [0xc1, 74],
    ]);
    expect(driver.writes, isEmpty);
    expect(transport.counts.value, (received: 1, sent: 0));
    await transport.connect('B', 'C');
    expect(driver.opened, {'B', 'C'});
    final query = GmSysex.requestPreset(127);
    await transport.send(query);
    expect(driver.writes.single.id, 'C');
    expect(driver.writes.single.bytes, query);
    expect(transport.counts.value, (received: 0, sent: 1));
    transport.resetCounts();
    expect(transport.counts.value, (received: 0, sent: 0));
    await transport.disconnect();
    expect(driver.opened, isEmpty);
    await expectLater(transport.send(query), throwsStateError);
  });

  test(
    'unclassified production routes accept queries and deny mutations',
    () async {
      // Even on the supported platform a valid reply cannot turn an
      // unclassified MIDI port into a wired one.
      final original = debugDefaultTargetPlatformOverride;
      addTearDown(() => debugDefaultTargetPlatformOverride = original);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await transport.refresh();
      final query = GmSysex.requestEditBuffer();
      final preset = GmPreset.fromBytes(List.filled(32, 0));
      final slot = GmSysex.writePreset(127, preset);
      for (final (input, output) in [('A', 'A'), ('B', 'C')]) {
        await transport.connect(input, output);
        expect(transport.connected, isTrue);
        await transport.send(query);
        driver.sources.add((
          id: input,
          bytes: GmSysex.reportPreset(0, preset, editBuffer: true),
        ));
        driver.sources.add((
          id: input,
          bytes: GmSysex.reportConfig([0, 0, 0, 0]),
        ));
        expect(transport.allowsLive, isFalse);
        expect(
          () => transport.beginLive(channel: 1, controllers: {29}),
          throwsStateError,
        );
        expect(
          () => transport.beginLive(channel: 1, allowWireless: true),
          throwsStateError,
        );
        for (final message in [
          [0xc0, 1],
          [0xb0, 7, 64],
          [0xb0, 9, 127],
          [0xb0, 20, 64],
          [0xb0, 30, 62],
          slot,
        ]) {
          expect(() => transport.prepareWrite([message]), throwsStateError);
        }
      }
      expect(driver.writes.map((w) => w.bytes), [query, query]);
    },
  );

  test('read requests cannot store, select or set parameters, live path strictly allowlisted', () async {
    final rehearsal = MidiTransport.rehearsal(driver: driver);
    addTearDown(rehearsal.dispose);
    await rehearsal.refresh();
    await rehearsal.connect('A', 'A');
    for (final message in [
      [0xc0, 0],
      [0xb0, 30, 127],
      [0xb0, 80, 127],
      [0xb0, 56, 128],
      [0xb0, 56, -1],
      [0xb0, 56, 1, 0xc0, 0],
      [0x1b0, 56, 1],
      [0x90, 60, 80],
      GmSysex.reportParameter(56, 127),
      [...GmSysex.requestConfig(), 0xc0, 1],
    ]) {
      await expectLater(rehearsal.send(message), throwsStateError);
      await expectLater(
        rehearsal.beginLive(channel: 1).send(message),
        throwsStateError,
      );
    }
    for (var cc = 0; cc <= 127; cc++) {
      final message = [0xbf, cc, 100];
      await expectLater(rehearsal.send(message), throwsStateError);
      final live = rehearsal.beginLive(channel: 16);
      if (liveControllers.contains(cc)) {
        await live.send(message);
      } else {
        await expectLater(live.send(message), throwsStateError);
      }
    }
    expect(driver.writes.length, liveControllers.length);
    expect(
      liveControllers.intersection({7, 9, 20, 30, 80, 120, 121, 123}),
      isEmpty,
    );
  });

  test(
    'half-open routes close on error and respect explicit disconnect',
    () async {
      await transport.refresh();
      driver.broken = 'C';
      await transport.connect('A', 'C');
      expect(transport.connected, isFalse);
      expect(transport.error, contains('busy'));
      expect(driver.opened, isEmpty);
      await transport.disconnect();
      driver.broken = null;
      await transport.refresh();
      expect(driver.opened, isEmpty);
      expect(transport.outputId, isNull);
    },
  );

  test('disconnect wins against a late successful open', () async {
    await transport.refresh();
    final gate = driver.opening = Completer<void>();
    final opening = transport.connect('A', 'A');
    await Future<void>.delayed(Duration.zero);
    final stopping = transport.disconnect();
    expect(driver.closes, isEmpty);
    gate.complete();
    await Future.wait([opening, stopping]);
    expect(driver.closes, ['A']);
    expect(driver.opened, isEmpty);
    expect(transport.connected, isFalse);
  });

  testWidgets(
    'automatic reconnection requires original names, IDs and directions',
    (tester) async {
      await transport.refresh();
      await transport.connect('B', 'C');
      driver.names.remove('C');
      driver.setup.add(null);
      await tester.pump(const Duration(milliseconds: 300));
      expect(transport.connected, isFalse);
      driver.names['C'] = 'Other device';
      await tester.pump(const Duration(seconds: 4));
      expect(driver.opened, isEmpty);
      driver.names['C'] = 'Return';
      await tester.pump(const Duration(seconds: 4));
      expect(transport.connected, isTrue);
      expect(driver.writes, isEmpty);
      await transport.disconnect();
    },
  );

  test(
    'WMI chunk reassembly, running status, clock, garbage and bounded SysEx',
    () {
      final decoder = WmiDecoder();
      expect(decoder.add([0, 2, 0xb3, 56]), isEmpty);
      expect(decoder.add([0xf8, 64, 57, 73, 0xc1, 1, 2, 0xf0, 1]), [
        [0xb3, 56, 64],
        [0xb3, 57, 73],
        [0xc1, 1],
        [0xc1, 2],
      ]);
      expect(decoder.add([0xfe, 2, 0xf7, 0xf0, 1, 0xc0, 3]), [
        [0xf0, 1, 2, 0xf7],
        [0xc0, 3],
      ]);
      expect(decoder.add([0xf0, ...List.filled(70000, 0), 0xf7, 0xc0, 12]), [
        [0xc0, 12],
      ]);
    },
  );

  test('WiFly beacon fields use the sender IP and a big-endian TCP port', () {
    final bytes = List.filled(110, 0);
    bytes.setAll(8, [5, 190]);
    bytes.setAll(32, 'wifly-EZX Ver: 4.41'.codeUnits);
    bytes.setAll(60, 'Practice rig'.codeUnits);
    final bridge = WmiDevice.parse(bytes, '192.0.2.1')!;
    expect(bridge.name, 'Practice rig');
    expect(bridge.host, '192.0.2.1');
    expect(bridge.port, 1470);
    expect(WmiDevice.parse(bytes.sublist(1), 'x'), isNull);
    bytes[32] = 0;
    expect(WmiDevice.parse(bytes, 'x'), isNull);
  });

  testWidgets('simsim and Enter reveal Simulator only for this MIDI dialog', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  scrollable: true,
                  content: ConnectionPanel(
                    transport: transport,
                    onSimulate: () => selected++,
                    onDisconnect: () {},
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('MIDI settings'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    Future<void> letters() async {
      for (final key in [
        LogicalKeyboardKey.keyS,
        LogicalKeyboardKey.keyI,
        LogicalKeyboardKey.keyM,
      ]) {
        await tester.sendKeyEvent(key);
      }
    }

    Future<void> enter() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    final simulator = find.text('Simulator');
    await press('MIDI settings');
    expect(simulator, findsNothing);
    await letters();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await letters();
    await enter();
    expect(simulator, findsNothing);
    await letters();
    await letters();
    expect(simulator, findsNothing);
    await enter();
    expect(simulator, findsOneWidget);
    expect(driver.opened, isEmpty);
    expect(driver.writes, isEmpty);
    expect(selected, 0);
    await press('Simulator');
    expect(selected, 1);
    await press('Close');
    await press('MIDI settings');
    expect(simulator, findsNothing);
    if (!kIsWeb) {
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      await letters();
      await letters();
      await enter();
      expect(simulator, findsNothing);
    }
    await press('Close');
  });

  testWidgets('connection picker fits a compact phone and requires selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertDialog(
            scrollable: true,
            content: ConnectionPanel(
              transport: transport,
              onSimulate: () {},
              onDisconnect: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Find MIDI devices'));
    await tester.pumpAndSettle();
    expect(find.text('Connect MIDI'), findsOneWidget);
    FilledButton connectButton() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect MIDI'),
    );
    expect(connectButton().onPressed, isNull);
    driver.names.removeWhere((id, _) => id != 'A');
    await tester.tap(find.text('Find MIDI devices'));
    await tester.pumpAndSettle();
    expect(connectButton().onPressed, isNotNull);
    expect(find.text('Offline'), findsOneWidget);
    expect(driver.opened, isEmpty);
    await transport.connect('A', 'A');
    await tester.pumpAndSettle();
    expect(find.text('MIDI open · Amp unconfirmed'), findsOneWidget);
    expect(find.text('Disconnect'), findsOneWidget);
    await transport.disconnect();
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(driver.opened, isEmpty);
  });
}
