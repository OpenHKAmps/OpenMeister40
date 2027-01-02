@TestOn('vm')
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/amp_hardware.dart';
import 'package:openmeister40/ui/bank_comparison.dart';
import 'package:openmeister40/ui/remote.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/fake_midi_driver.dart';
import 'analyze_probe.dart' show verifiedProbeReplies;
import 'faceplate_sweep.dart';

/// Opt in with OPENMEISTER_PROBE pointing to a complete private probe directory.
/// Match by request, since the editor starts with the panel, unlike the probe.
/// No probe endpoint identifiers, host drivers or network connections are used.
class _Replay extends FakeMidiDriver {
  _Replay(Directory root) : replies = verifiedProbeReplies(root) {
    names.removeWhere((id, _) => id != 'A');
    onWrite = _answer;
  }

  // The analyzer verifies captured requests against these exact messages.
  final requests = {
    'panel': GmSysex.requestEditBuffer(),
    'config': GmSysex.requestConfig(),
    'bank1': GmSysex.requestBank(),
    'bank2': GmSysex.requestBank(),
  };
  final Map<String, List<int>> replies;
  final log = <String>[];
  int banks = 0;

  void _answer(List<int> request) {
    final key = GmSysex.isReadRequest(request)
        ? requests.keys
              .where((k) => listEquals(requests[k], request))
              .firstOrNull
        : null;
    if (key == null) {
      log.add('unexpected');
      throw StateError('Unrecognized MIDI request.');
    }
    final step = key == 'bank1' ? 'bank${1 + banks++ % 2}' : key;
    log.add(step);
    sources.add((id: 'A', bytes: replies[step]!));
  }

  void check(List<String> expected) {
    // Compare only labels, never dump the contents of a private wire frame.
    expect(log, expected);
    expect(writes.length, expected.length);
    for (final (i, sent) in writes.indexed) {
      expect(sent.id, 'A');
      expect(listEquals(sent.bytes, requests[expected[i]]), isTrue);
    }
  }
}

Finder _control(String name) => find.byWidgetPredicate(
  (w) => w is AmpControl && w.label == name,
  description: 'control $name',
);

AmpHardware _cap(WidgetTester tester, int cc) {
  final paint = find.descendant(
    of: find.byKey(ValueKey('cc-$cc')),
    matching: find.byType(CustomPaint),
  );
  return tester
      .widgetList<CustomPaint>(paint)
      .map((p) => p.painter)
      .whereType<AmpHardware>()
      .single;
}

/// Compare actual value labels and LCD segments, not just the state passed
/// into AmpEditor. Values are computed from the decoded native eight-bit data.
void _checkTone(WidgetTester tester, Map<int, int> raw) {
  final controls = tester.widgetList<AmpControl>(find.byType(AmpControl));
  for (final cc in [1, 4, 21, 22, 23, 24, 25, 26, 27, 28, 29, 56, 57]) {
    final finder = find.byKey(ValueKey('cc-$cc'));
    final value = switch (cc) {
      4 => (51 + raw[4]! * 1309 / 255).round(),
      26 => ((raw[12]! & 63) * 100 / 63).round(),
      _ => (raw[cc]! * 100 / 255).round(),
    };
    final dial = tester.widget<AmpControl>(finder);
    expect(
      dial.value == (cc == 4 ? '$value ms' : '$value%'),
      isTrue,
      reason: 'CC$cc readout',
    );
    final lcd = tester.widget<SegmentText>(
      find.descendant(of: finder, matching: find.byType(SegmentText)),
    );
    expect(lcd.text == '$value', isTrue, reason: 'CC$cc LCD');
  }
  final bpm = (60000 / (51 + raw[4]! * 1309 / 255)).round();
  expect(
    tester.widget<AmpControl>(_control('Beats per minute')).value == '$bpm',
    isTrue,
  );
  for (final (cc, index, labels) in [
    (31, raw[31]! ~/ 42, ['Clean', 'Crunch', 'Lead', 'Ultra']),
    (30, raw[30]! ~/ 31, ['Silent', '1 W', '5 W', '20 W', '40 W']),
    (12, raw[12]! >> 6, ['Chorus', 'Flanger', 'Phaser', 'Tremolo']),
  ]) {
    final selector = tester.widget<AmpControl>(find.byKey(ValueKey('cc-$cc')));
    expect(selector.value == labels[index], isTrue, reason: 'CC$cc selector');
  }
  // Check rendering of transient effects against the editor state only.
  // A level report alone does not establish the polarity of bypass flags.
  final projected = tester.widget<AmpEditor>(find.byType(AmpEditor)).values;
  for (final item in const {
    52: 'MODULATION',
    53: 'DELAY',
    54: 'REVERB',
    55: 'FX LOOP',
    63: 'NOISE GATE',
    64: 'BOOST',
  }.entries) {
    final button = controls.singleWhere((c) => c.label == item.value);
    final active = item.key < 55
        ? projected[item.key]! >= 64
        : raw[item.key] != 0;
    expect(button.value == 'On', active, reason: item.value);
  }
}

/// Only explicit setup and verification reads may reach the driver.
/// A response emitted in reaction to the input sweep fails the test even
/// if the transport catches the resulting driver error.
Future<void> _externalKnob(WidgetTester tester, ReverbSweep sweep) async {
  final driver = FakeMidiDriver();
  final requests = [
    (GmSysex.requestEditBuffer(), sweep.panel),
    (GmSysex.requestConfig(), sweep.config),
    if (sweep.readback case final readback?)
      (GmSysex.requestEditBuffer(), readback),
  ];
  var allowed = 2;
  driver.onWrite = (bytes) {
    final index = driver.writes.length - 1;
    if (index >= allowed || !listEquals(bytes, requests[index].$1)) {
      throw StateError('Unexpected outbound MIDI in external knob replay.');
    }
    driver.sources.add((id: 'A', bytes: requests[index].$2));
  };
  final root = Directory.systemTemp.createTempSync('openmeister-sweep-');
  addTearDown(() => root.deleteSync(recursive: true));
  final catalog = Catalog(root: root);
  await tester.runAsync(catalog.open);
  final midi = MidiTransport(driver: driver);
  final studio = Workstation(catalog, midi, root: root);
  await tester.binding.setSurfaceSize(const Size(1024, 748));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
  await midi.refresh();
  await midi.connect('A', 'A');
  await tester.pumpAndSettle();
  await studio.amp.requestConfig();
  await tester.pumpAndSettle();
  await tester.tap(find.text('SHOW VALUES'));
  await tester.pumpAndSettle();

  final expected = {...GmSysex.decode(sweep.panel).preset.values};
  void verify() {
    final editor = tester.widget<AmpEditor>(find.byType(AmpEditor));
    expect(
      editor.hardware && studio.amp.panelCurrent && !studio.amp.live,
      isTrue,
    );
    expect(mapEquals(editor.rawValues, expected), isTrue);
    expect(editor.values[29] == (expected[29]! >> 1), isTrue);
    _checkTone(tester, expected);
    final angle = (expected[29]! / 255 - .5) * math.pi * 1.5;
    expect((_cap(tester, 29).angle - angle).abs() < 1e-10, isTrue);
    expect(driver.writes.length, allowed);
    expect(studio.amp.error == null, isTrue);
  }

  verify();
  for (final message in sweep.updates) {
    final frame = GmSysex.decode(message);
    expected[29] = frame.value;
    driver.sources.add((id: 'A', bytes: message));
    await tester.pump(const Duration(milliseconds: 16));
    verify();
  }
  await tester.pump(const Duration(seconds: 1));
  verify();
  if (sweep.readback case final readback?) {
    expect(
      mapEquals(GmSysex.decode(readback).preset.values, expected),
      isTrue,
      reason: 'Final panel does not match the external Reverb sweep.',
    );
    allowed++;
    await studio.amp.refresh();
    await tester.pumpAndSettle();
    verify();
  }
  await tester.pumpWidget(const SizedBox());
  expect(driver.writes.length, allowed);
  await driver.sources.close();
  await driver.setup.close();
  catalog.dispose();
}

void main() {
  testWidgets(
    'Synthetic external Reverb sweep preserves the low bit and never echoes',
    (tester) => _externalKnob(tester, syntheticSweep()),
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  final path = Platform.environment['OPENMEISTER_FACEPLATE'];
  final finalProbe = Platform.environment['OPENMEISTER_FINAL_PROBE'];
  if (path != null || finalProbe != null) {
    testWidgets(
      'Recorded external Reverb sweep reaches the editor without echo',
      (tester) async {
        if (path == null || path.isEmpty || finalProbe?.isEmpty == true) {
          fail(
            'Set OPENMEISTER_FACEPLATE to the workstation capture directory.',
          );
        }
        final sweep = recordedSweep(
          Directory(path),
          finalProbe == null ? null : Directory(finalProbe),
        );
        await _externalKnob(tester, sweep);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'Deluxe 40 capture through macOS editor, backup, comparison and reconnect',
    (tester) async {
      final path = Platform.environment['OPENMEISTER_PROBE'];
      if (path == null || path.isEmpty) {
        fail('Set OPENMEISTER_PROBE to a verified probe directory.');
      }
      final replay = _Replay(Directory(path));
      final panel = GmSysex.decode(replay.replies['panel']!).preset.values;
      final config = GmSysex.decode(replay.replies['config']!).config;
      final bank = GmSysex.decode(replay.replies['bank1']!).bank;
      final root = Directory.systemTemp.createTempSync('openmeister-replay-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final midi = MidiTransport(driver: replay);
      final studio = Workstation(catalog, midi, root: root);
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            colorSchemeSeed: Colors.blue,
            scaffoldBackgroundColor: Colors.black,
          ),
          home: Remote(studio: studio),
        ),
      );

      Future<void> press(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      AmpEditor editor() => tester.widget<AmpEditor>(find.byType(AmpEditor));

      await press(find.text('AMP'));
      await press(find.text('Find MIDI devices'));
      for (final index in [0, 1]) {
        await press(find.byType(DropdownButton<String>).at(index));
        await press(find.text('Interface (A)').last);
      }
      await press(find.text('Connect MIDI'));
      expect(find.text('AMP • Monitor'), findsOneWidget);
      expect(editor().slotKnown, isFalse);
      expect(
        tester.widget<AmpControl>(_control('Preset slot')).value,
        'SLOT UNKNOWN',
      );
      await press(find.text('SHOW VALUES'));
      _checkTone(tester, panel);
      replay.check(['panel']);
      await press(find.text('GLOBAL SETTINGS'));
      await press(find.text('Read amp settings'));
      await tester.tapAt(const Offset(3, 3));
      await tester.pumpAndSettle();
      replay.check(['panel', 'config']);
      for (final cc in [24, 25]) {
        expect(_cap(tester, cc).global == config.globalEq, isTrue);
      }
      expect(_cap(tester, 30).global == config.globalSoak, isTrue);
      expect(editor().speakerConnected == config.speakerConnected, isTrue);
      final jack = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<SpeakerSymbol>()
          .singleWhere((symbol) => symbol.jack);
      expect(
        (jack.color == Colors.red) == (config.speakerConnected == false),
        isTrue,
      );
      expect(
        tester.widget<AmpControl>(_control('GLOBAL MUTE')).value == 'On',
        config.globalMute,
      );
      await press(_control('BACKUP SELECTED MEMORY'));
      // Let the OS complete real asynchronous catalog I/O while advancing
      // Flutter's test clock independently of filesystem timing.
      for (var n = 0; n < 200 && catalog.items.length == 1; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final reads = ['panel', 'config', 'bank1', 'bank2'];
      replay.check(reads);
      expect(find.text('Backup saved to Library.'), findsOneWidget);
      final disk = Catalog(root: root);
      await tester.runAsync(disk.open);
      expect(disk.warnings, isEmpty);
      expect(disk.items.length, 2);
      expect(disk.current.backup, isFalse);
      final saved = disk.items.singleWhere((item) => item.backup);
      expect(listEquals(saved.dump, replay.replies['bank1']), isTrue);
      expect(saved.library.presets.length, 128);
      for (final (i, tone) in bank.indexed) {
        expect(
          mapEquals(saved.library.presets[i].toSysex(), tone.values),
          isTrue,
          reason: 'Disk slot ${i + 1}',
        );
      }
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await press(find.text('COMPARE'));
      expect(editor().comparing, isFalse);
      expect(find.textContaining('AMP slot unknown'), findsOneWidget);
      expect(editor().changed, isEmpty);
      _checkTone(tester, panel);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      final hold = await tester.startGesture(
        tester.getCenter(find.text('COMPARE')),
      );
      await tester.pump(const Duration(milliseconds: 3100));
      await hold.up();
      await tester.pumpAndSettle();
      final report = tester
          .widget<ComparisonPage>(find.byType(ComparisonPage))
          .comparison;
      final expected = <int>[
        for (final (i, tone) in bank.indexed)
          if (!mapEquals(tone.values, catalog.library.presets[i].toSysex())) i,
      ];
      expect(
        listEquals(report.changes.map((row) => row.slot).toList(), expected),
        isTrue,
      );
      expect(
        find.text(
          '${expected.length} of 128 slots ${expected.length == 1 ? "differs" : "differ"}',
        ),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      reads.add('bank1');
      replay.check(reads);

      await press(_control('Preset name'));
      await press(find.textContaining(RegExp(r'^4\. ')));
      await press(find.text('Preview'));
      expect(find.text('AMP • Preview'), findsOneWidget);
      expect(editor().slot, 3);
      _checkTone(tester, bank[3].values);
      // Edit only the local preview. Neither comparison nor leaving it
      // authorizes a MIDI command.
      final gain = find.byKey(const ValueKey('cc-56'));
      await tester.drag(gain, Offset(0, bank[3].values[56]! > 127 ? 50 : -50));
      await tester.pumpAndSettle();
      final changed = tester.widget<AmpControl>(gain).value;
      await press(find.text('COMPARE'));
      expect(editor().comparing, isTrue);
      _checkTone(tester, bank[3].values);
      expect(_cap(tester, 56).changed, isTrue);
      await press(find.text('COMPARE'));
      expect(tester.widget<AmpControl>(gain).value == changed, isTrue);
      replay.check(reads);
      for (final online in [false, true]) {
        if (online) {
          replay.names['A'] = 'Interface';
        } else {
          replay.names.clear();
        }
        replay.setup.add(null);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(editor().connected, online);
        expect(editor().hardware, online);
      }
      expect(find.text('AMP • Monitor'), findsOneWidget);
      _checkTone(tester, panel);
      expect(studio.amp.rawBank.length, 128);
      expect(listEquals(studio.amp.bankDump, replay.replies['bank2']), isTrue);
      expect(studio.amp.live, isFalse);
      expect(editor().slotKnown, isFalse);
      expect(studio.previous, isNull);
      reads.addAll(['panel', 'bank2']);
      replay.check(reads);

      await press(find.text('GLOBAL SETTINGS'));
      await press(find.text('MIDI connection'));
      await press(find.text('Disconnect'));
      await tester.pump(const Duration(seconds: 4));
      expect(editor().connected, isFalse);
      expect(replay.opened, isEmpty);
      replay.check(reads);
      await tester.pumpWidget(const SizedBox());
      await replay.sources.close();
      await replay.setup.close();
      disk.dispose();
      catalog.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
