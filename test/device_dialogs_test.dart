@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/bank_comparison.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/preset_menu.dart';
import 'package:openmeister40/ui/remote.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_midi_driver.dart';

class _WiredFixture extends FakeMidiDriver {
  static const identity = [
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

  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Duplex',
      canReceive: true,
      canSend: true,
      connected: opened.contains('A'),
      wired: true,
    ),
  ];
}

/// Fake wired peer for settings. Keep its mute, reserved and status bytes
/// independent of the editor so accidental setup changes are observable.
class _SettingsPeer extends _WiredFixture {
  _SettingsPeer(this.tester, this.config, {int? startSlot}) {
    final model = SimulatedAmp();
    if (startSlot != null) model.exchange([0xc0, startSlot]);
    onWrite = (bytes) {
      void respond(List<int> data) => sources.add((id: 'A', bytes: data));
      if (GmIdentity.isRequest(bytes)) return respond(_WiredFixture.identity);
      if (startSlot != null && bytes.first == 0xc0) {
        // No echo. A fresh panel read must confirm recall.
        model.exchange(bytes);
        return;
      }
      if (bytes.first == 0xb0 && (bytes[1] == 7 || bytes[1] == 20)) {
        return; // Pedal sends do not guarantee a reply.
      }
      final frame = GmSysex.decode(bytes);
      commands.add(frame.command);
      if (frame.command == 0x50) {
        sent = frame.payload;
        config.setRange(0, 3, frame.payload);
      } else if (frame.command == 0x10) {
        if (!delaySettings) replySettings();
      } else {
        respond(model.exchange(bytes));
      }
    };
  }
  final WidgetTester tester;
  final List<int> config;
  final commands = <int>[];
  bool delaySettings = false;
  List<int>? sent;
  late final MidiTransport midi;
  late final Workstation studio;

  void replySettings() =>
      sources.add((id: 'A', bytes: GmSysex.reportConfig(config)));

  // Return from the MIDI write, but hold the reply across multiple frames.
  // A synchronous reply can hide a disabled button or a progress flash.
  Future<void> holdHealthCheck() async {
    commands.clear();
    delaySettings = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 150));
    expect(commands, [0x10]);
  }

  Future<void> mountEditor({Size size = const Size(360, 640)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(sources.close);
    addTearDown(setup.close);
    midi = MidiTransport(driver: this);
    final root = Directory.systemTemp.createTempSync('openmeister-setup-');
    addTearDown(() => root.deleteSync(recursive: true));
    final catalog = Catalog(root: root);
    await tester.runAsync(catalog.open);
    studio = Workstation(catalog, midi, root: root);
    await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    await midi.refresh();
    await midi.connect('A', 'A');
    await tester.pumpAndSettle();
  }

  Future<void> press(String name) async {
    final button = find.text(name);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> settings() async {
    tester
        .widget<AmpEditor>(find.byType(AmpEditor))
        .onAction(EditorAction.settings);
    await tester.pumpAndSettle();
  }
}

void expectSinglePrompt(String title, String action) {
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(find.text(title), findsOneWidget);
  expect(find.text(action), findsOneWidget);
  expect(find.text('Cancel'), findsOneWidget);
  expect(find.byType(EditableText), findsNothing);
  expect(find.byType(Checkbox), findsNothing);
}

void main() {
  testWidgets('Amp menus and fault flags keep MIDI read-only until cleared', (
    tester,
  ) async {
    final config = [16, 0, 36, 1];
    final peer = _SettingsPeer(tester, config);
    await peer.mountEditor(size: const Size(1024, 748));
    final midi = peer.midi;
    final studio = peer.studio;
    final amp = studio.amp;
    for (final (flags, status, title, help) in [
      (2, 0, 'Amp MIDI menu open', 'Exit menu on amp'),
      (8, 0, 'Amp global menu open', 'Exit menu on amp'),
      (16, 0, 'Amp test mode', 'Exit test mode'),
      (0, 8, 'Amp power failure', 'Check amp power'),
      (26, 8, 'Amp power failure', 'Check amp power'),
    ]) {
      studio.enableLive();
      expect(amp.live, isTrue);
      peer.writes.clear();
      config[2] = 36 | flags;
      config[3] = 1 | status;
      peer.replySettings();
      await tester.pumpAndSettle();
      expect(amp.live, isFalse);
      expect(find.text(title), findsOneWidget);
      expect(find.text('Monitor only · $help'), findsOneWidget);
      expect(midi.verifiedIdentity, isNotNull);
      expect(midi.allowsStore, isFalse);
      expect(midi.allowsSetup, isFalse);
      expect(midi.allowsMute, isFalse);
      expect(midi.allowsPedals, isFalse);
      expect(midi.allowsAudition, isFalse);
      expect(midi.allowsRecall, isFalse);
      expect(midi.allowsGlobalSoak, isFalse);
      expect(midi.allowsSpeakerOff, isFalse);
      expect(midi.allowsPower, isFalse);
      expect(studio.enableLive, throwsStateError);
      expect(
        () => midi.prepareWrite([
          [0xb0, 7, 1],
        ]),
        throwsStateError,
      );
      await peer.settings();
      expect(find.text('$title. $help.'), findsOneWidget);
      await tester.tap(find.byTooltip('Close settings'));
      await tester.pumpAndSettle();

      // Compact reports cannot report menu or power flags.
      peer.sources.add((id: 'A', bytes: GmSysex.reportConfig([0, 0])));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(midi.allowsLive, isFalse);
      expect(peer.writes, isEmpty);

      config[2] = 36;
      config[3] = 1;
      await amp.requestConfig();
      await tester.pumpAndSettle();
      expect(peer.writes.single.bytes, GmSysex.requestConfig());
      expect(find.text(title), findsNothing);
      expect(midi.allowsLive, isTrue);
      expect(amp.live, isFalse);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A menu opening revokes a pending pedal even after exit', (
    tester,
  ) async {
    final peer = _SettingsPeer(tester, [16, 0, 0, 1]);
    await peer.mountEditor();
    final plan = peer.midi.prepareWrite([
      [0xb0, 7, 1],
    ]);
    peer.writes.clear();
    peer.config[2] = 2;
    peer.replySettings();
    peer.config[2] = 0;
    peer.replySettings();
    await tester.pumpAndSettle();
    expect(peer.midi.allowsPedals, isTrue);
    expect(plan.authorize, throwsStateError);
    expect(peer.writes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Simulator restores directly while copying to APP still needs approval',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('om40-simulator-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final catalog = Catalog(root: dir);
      await tester.runAsync(catalog.open);
      final driver = FakeMidiDriver();
      addTearDown(driver.sources.close);
      addTearDown(driver.setup.close);
      final studio = Workstation(
        catalog,
        MidiTransport(driver: driver),
        root: dir,
      );
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await studio.switchConnection(true);
        studio.edit(56, 90);
        await studio.store(0);
        await studio.backup();
        await studio.switchConnection(true);
      });
      await tester.pumpAndSettle();
      Future<void> act(EditorAction action) async {
        tester.widget<AmpEditor>(find.byType(AmpEditor)).onAction(action);
        await tester.pumpAndSettle();
      }

      expect(studio.previous, isNotNull);
      await act(EditorAction.storeHold);
      expect(find.text('Copy stored AMP tone to APP?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await act(EditorAction.compare);
      await act(EditorAction.storeHold);
      expect(find.byType(AlertDialog), findsNothing);
      expect(studio.previous, isNull);
      expect(studio.amp.bank[0]![56], 90);
      expect(studio.amp.compare(studio.transferData), isNotEmpty);
      await act(EditorAction.transfer);
      expect(find.byType(AlertDialog), findsNothing);
      expect(studio.amp.compare(studio.transferData), isEmpty);
      expect(driver.writes, isEmpty);
    },
  );

  testWidgets('Empty MIDI discovery stays in the connection bar', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('om40-empty-scan-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final catalog = Catalog(root: dir);
    await tester.runAsync(catalog.open);
    final driver = FakeMidiDriver();
    addTearDown(driver.sources.close);
    addTearDown(driver.setup.close);
    final studio = Workstation(
      catalog,
      MidiTransport(driver: driver),
      root: dir,
    );
    await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    await tester.pumpAndSettle();
    driver.names.clear();
    expect(find.text('Amp offline'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Connect amp'));
      await tester.pumpAndSettle();
      expect(find.text('No MIDI devices found'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    }
    driver.names['A'] = 'USB MIDI';
    await studio.midi.refresh();
    await tester.pumpAndSettle();
    expect(find.text('No MIDI devices found'), findsNothing);
    expect(find.text('Amp offline'), findsOneWidget);
    expect(driver.opened, isEmpty);
    expect(driver.writes, isEmpty);
  });

  testWidgets('An AMP health check leaves the Revert preview open', (
    tester,
  ) async {
    final peer = _SettingsPeer(tester, [0, 0, 0, 0]);
    await peer.mountEditor(size: const Size(1024, 748));
    final amp = peer.studio.amp;
    final gain = amp.values[56]!;
    peer.studio.edit(56, gain == 0 ? 1 : 0);
    await tester.pumpAndSettle();
    final preview = find.text(amp.toneRevert!.preview);
    final button = find.text('REVERT');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(preview, findsOneWidget);

    final editor = find.byType(AmpEditor);
    final originalSize = tester.getSize(editor);
    expect(originalSize.height, greaterThan(500));
    await peer.holdHealthCheck();
    expect(tester.getSize(editor), originalSize);
    expect(preview, findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    peer.replySettings();
    await tester.pumpAndSettle();
    expect(preview, findsOneWidget);
    await mouse.removePointer();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(amp.values[56], gain);
    expect(find.text('REDO'), findsOneWidget);
    expect(peer.commands, [0x10]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Only an explicit settings read shows jack progress', (
    tester,
  ) async {
    final peer = _SettingsPeer(tester, [0, 0, 0, 0]);
    await peer.mountEditor(size: const Size(1024, 980));
    final editor = find.byType(AmpEditor);
    final originalSize = tester.getSize(editor);
    await peer.settings();
    final jack = find.text('Recheck speaker jack');
    final checking = find.text('Checking speaker jack…');
    expect(jack, findsOneWidget);
    await peer.holdHealthCheck();
    expect(tester.getSize(editor), originalSize);
    expect(checking, findsNothing);
    expect(jack, findsOneWidget);
    final amp = peer.studio.amp;
    final omni = amp.omni;
    await tester.tap(find.text('APP Omni mode'));
    await tester.pump();
    expect(amp.omni, !omni);
    // A local interaction rebuilds the dialog while the poll is still in flight.
    expect(jack, findsOneWidget);
    expect(checking, findsNothing);
    peer.replySettings();
    await tester.pumpAndSettle();
    expect(amp.omni, !omni);

    await tester.ensureVisible(jack);
    await tester.tap(jack);
    await tester.pump();
    expect(peer.commands, [0x10, 0x10]);
    expect(checking, findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getSize(editor), originalSize);
    peer.replySettings();
    await tester.pumpAndSettle();
    expect(tester.getSize(editor), originalSize);
    expect(jack, findsOneWidget);
    expect(checking, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final mismatch in [false, true]) {
    testWidgets(
      'Live waits for the health check and rechecks the channel (mismatch=$mismatch)',
      (tester) async {
        final peer = _SettingsPeer(tester, [0, 0, 0, 0]);
        await peer.mountEditor(size: const Size(1024, 980));
        await peer.settings();
        await peer.holdHealthCheck();
        await tester.tap(find.text('Live edits'));
        await tester.pump();
        expect(peer.studio.amp.live, isFalse);
        if (mismatch) peer.config[0] = 1; // AMP now receives on channel 2.
        peer.replySettings();
        await tester.pumpAndSettle();
        expect(peer.studio.amp.live, !mismatch);
        if (mismatch) {
          expect(
            find.textContaining('Set APP MIDI channel to 2'),
            findsOneWidget,
          );
        }
        expect(peer.commands, [0x10]);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('The bar and MIDI settings count down the same three retries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final root = Directory.systemTemp.createTempSync('om40-retry-');
    addTearDown(() => root.deleteSync(recursive: true));
    final catalog = Catalog(root: root);
    await tester.runAsync(catalog.open);
    final driver = _WiredFixture();
    final midi = MidiTransport(driver: driver);
    final studio = Workstation(catalog, midi, root: root);
    await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    await tester.tap(find.text('Connect amp'));
    await tester.pump();
    await tester.pump(studio.amp.timeout);
    await tester.pump();
    expect(find.text('Retry 1/3 in 5s'), findsOneWidget);
    await tester.tap(find.text('MIDI settings'));
    await tester.pumpAndSettle();
    expect(find.text('Disconnect'), findsOneWidget);
    for (var attempt = 1; attempt <= 3; attempt++) {
      for (var seconds = 5; seconds >= 1; seconds--) {
        expect(find.text('Retry $attempt/3 in ${seconds}s'), findsNWidgets(2));
        expect(find.text('Retry'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Retry $attempt/3…'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 2));
    }
    expect(find.text('Connection lost'), findsNWidgets(2));
    expect(find.text('Retry'), findsNWidgets(2));
    expect(driver.writes, hasLength(4));
    final model = SimulatedAmp();
    driver.onWrite = (message) => driver.sources.add((
      id: 'A',
      bytes: GmIdentity.isRequest(message)
          ? _WiredFixture.identity
          : model.exchange(message),
    ));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Retry'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Deluxe 40 connected'), findsNWidgets(2));
    expect(find.text('Retry'), findsNothing);
    expect(studio.amp.live, isFalse);
    await tester.pumpWidget(const SizedBox());
    await driver.sources.close();
    await driver.setup.close();
    catalog.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final stale in [true, false]) {
    testWidgets(
      stale
          ? 'Mute intent cannot silently turn into Unmute'
          : 'Interrupted unmute does not leave a positive mute claim',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 748));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final driver = _WiredFixture();
        final model = SimulatedAmp();
        if (!stale) model.exchange([176, 9, 127]);
        void emit(List<int> bytes) =>
            driver.sources.add((id: 'A', bytes: bytes));
        driver.onWrite = (message) {
          if (GmIdentity.isRequest(message)) {
            emit(_WiredFixture.identity);
            return;
          }
          final response = model.exchange(message);
          if (!stale && message.length == 3 && message[1] == 9) {
            emit([176, 4, 79]);
            return;
          }
          emit(response);
        };
        final midi = MidiTransport(driver: driver);
        final root = Directory.systemTemp.createTempSync('om40-mute-');
        addTearDown(() => root.deleteSync(recursive: true));
        final catalog = Catalog(root: root);
        await tester.runAsync(catalog.open);
        final studio = Workstation(catalog, midi, root: root);
        await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pumpAndSettle();
        AmpEditor editor() => tester.widget<AmpEditor>(find.byType(AmpEditor));
        expect(midi.allowsMute, true);
        expect(editor().muted, !stale);
        driver.writes.clear();
        if (stale) model.exchange([176, 9, 127]);
        expect(model.muted, true);
        editor().onAction(EditorAction.mute);
        await tester.pumpAndSettle();
        final commands = driver.writes
            .map((e) => e.bytes)
            .where((b) => b.length == 3)
            .toList();
        if (stale) {
          expect(commands, isEmpty);
          expect(editor().muted, isTrue);
          expect(model.muted, true);
        } else {
          expect(commands, [
            [0xb0, 9, 0],
          ]);
          expect(model.muted, false);
          expect(studio.amp.reportedMute, isNot(true));
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  testWidgets('Managing the same bank preserves the unsaved APP sound', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1024, 748));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('om40-manage-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final catalog = Catalog(root: dir);
    await t.runAsync(catalog.open);
    final studio = Workstation(
      catalog,
      MidiTransport(driver: FakeMidiDriver()),
      root: dir,
    );
    await t.pumpWidget(MaterialApp(home: Remote(studio: studio)));
    studio.edit(56, 99);
    await t.pumpAndSettle();
    expect(studio.app.values[56], 99);
    t.widget<AmpEditor>(find.byType(AmpEditor)).onAction(EditorAction.library);
    await t.pumpAndSettle();
    await t.tap(find.text('Manage'));
    await t.pumpAndSettle();
    expect(find.text('Discard'), findsOneWidget);
    expect(studio.app.values[56], 99);
    expect(studio.app.toneRevert, isNotNull);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    expect(studio.app.values[56], 99);
  });

  for (final (wired, verified) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'Route-specific controls and mute feedback (wired $wired, identity $verified)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 748));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final driver = wired ? _WiredFixture() : FakeMidiDriver();
        final model = SimulatedAmp();
        driver.onWrite = (message) {
          if (GmIdentity.isRequest(message)) {
            if (verified) {
              driver.sources.add((id: 'A', bytes: _WiredFixture.identity));
            }
            return;
          }
          driver.sources.add((id: 'A', bytes: model.exchange(message)));
        };
        final midi = MidiTransport(driver: driver);
        final root = Directory.systemTemp.createTempSync('openmeister-routes-');
        addTearDown(() => root.deleteSync(recursive: true));
        final catalog = Catalog(root: root);
        await tester.runAsync(catalog.open);
        final studio = Workstation(catalog, midi, root: root);
        await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pumpAndSettle();
        AmpEditor editor() => tester.widget<AmpEditor>(find.byType(AmpEditor));
        Future<void> action(EditorAction event) async {
          editor().onAction(event);
          await tester.pumpAndSettle();
        }

        Future<void> press(String name) async {
          final control = find.text(name);
          await tester.ensureVisible(control);
          await tester.pumpAndSettle();
          await tester.tap(control);
          await tester.pumpAndSettle();
        }

        expect(midi.allowsLive, verified);
        if (verified) {
          expect(find.text('Deluxe 40 connected'), findsOneWidget);
          expect(find.text('Firmware 1.16 · Live off'), findsOneWidget);
        }
        await action(EditorAction.settings);
        expect(find.text('APP Omni mode'), findsOneWidget);
        expect(find.text('AMPLIFIER'), findsOneWidget);
        expect(find.text('Keep EQ across presets'), findsNothing);
        expect(find.text('Keep Power Soak across presets'), findsNothing);
        expect(
          find.text('Edit amplifier settings'),
          verified ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Set amplifier Power Soak'),
          verified ? findsOneWidget : findsNothing,
        );
        expect(find.text('Transfer history'), findsOneWidget);
        expect(find.text('Read current tone'), findsOneWidget);
        if (verified) {
          expect(find.text('1.16'), findsOneWidget);
          expect(studio.amp.config, isNotNull);
          expect(
            find.text('AMP global EQ and Power Soak unknown'),
            findsNothing,
          );
          await press('Edit amplifier settings');
          for (final name in ['Global power amp EQ', 'Global power soak']) {
            expect(find.widgetWithText(SwitchListTile, name), findsNothing);
          }
          final apply = find.ancestor(
            of: find.text('Apply changes'),
            matching: find.bySubtype<ButtonStyleButton>(),
          );
          expect(tester.widget<ButtonStyleButton>(apply).onPressed, isNull);
          await press('Omni mode');
          expect(tester.widget<ButtonStyleButton>(apply).onPressed, isNotNull);
          expect(find.byType(EditableText), findsNothing);
          expect(find.byType(Checkbox), findsNothing);
          await press('Cancel');
          expect(studio.amp.omni, isFalse);
          expect(studio.amp.config?.omni, isFalse);
          await action(EditorAction.settings);
          // APP Omni changes incoming filtering only. It cannot make the
          // amplifier listen to a different outgoing channel.
          await press('APP Omni mode');
          expect(studio.amp.omni, isTrue);
          driver.sources.add((
            id: 'A',
            // Isolate receiver filtering from a speaker jack transition.
            bytes: GmSysex.reportConfig([1, 0, 0, 0]),
          ));
          await tester.pumpAndSettle();
          final liveSwitch = find.widgetWithText(SwitchListTile, 'Live edits');
          expect(tester.widget<SwitchListTile>(liveSwitch).onChanged, isNull);
          expect(
            find.textContaining('Set APP MIDI channel to 2'),
            findsOneWidget,
          );
          expect(studio.amp.channel, 1);
          await press('APP Omni mode');
          await press('Read amp settings');
          expect(find.textContaining('Set APP MIDI channel'), findsNothing);
          expect(studio.amp.live, isFalse);
          await press('Live edits');
          expect(studio.amp.live, isTrue);
          expect(find.text('Firmware 1.16 · Live'), findsOneWidget);
          expect(find.text('Audition APP slot 1'), findsOneWidget);
          await press('Live edits');
          expect(studio.amp.live, isFalse);
        } else {
          expect(
            find.textContaining(
              wired
                  ? 'identity unconfirmed. Try Global Settings'
                  : 'same wired MIDI interface',
            ),
            findsOneWidget,
          );
          expect(find.text('Live edits'), findsNothing);
          if (wired) {
            expect(find.text('Deluxe 40 identity unconfirmed'), findsOneWidget);
            expect(find.text('1.16'), findsNothing);
          }
        }
        await press('Expression pedals');
        expect(find.byType(Slider), verified ? findsNWidgets(2) : findsNothing);
        expect(find.textContaining('Even at 127'), findsOneWidget);
        await press('Close');
        await action(EditorAction.store);
        expect(studio.storing, verified);
        if (verified) {
          await action(EditorAction.store);
        } else {
          await action(EditorAction.transfer);
          expect(
            find.textContaining('AMP writes are unavailable'),
            findsOneWidget,
          );
        }
        await action(EditorAction.compareHold);
        expect(find.byType(ComparisonPage), findsOneWidget);
        expect(catalog.items.length, 1);
        await tester.pageBack();
        await tester.pumpAndSettle();
        final power = editor().values[30];
        editor().onChange(30, power == 0 ? 127 : 0);
        await tester.pumpAndSettle();
        expect(editor().values[30], power);
        final beforeMute = driver.writes.length;
        if (verified) studio.enableLive();
        editor().onAction(EditorAction.mute);
        editor().onAction(EditorAction.mute);
        await tester.pumpAndSettle();
        if (verified) {
          expect(find.byType(AlertDialog), findsNothing);
          expect(editor().muted, isTrue);
          expect(studio.amp.live, isFalse);
          expect(find.textContaining('Live edits are now off'), findsOneWidget);
          // Dismiss the Live notice without advancing into a scheduled poll.
          ScaffoldMessenger.of(tester.element(find.byType(AmpEditor)))
              .removeCurrentSnackBar();
          await tester.pumpAndSettle();
          await action(EditorAction.mute);
          expect(find.byType(SnackBar), findsNothing);
          expect(find.byType(AlertDialog), findsNothing);
          expect(editor().muted, isFalse);
          expect(driver.writes.skip(beforeMute).map((m) => m.bytes), [
            for (final value in [127, 0]) ...[
              GmSysex.requestConfig(),
              GmSysex.requestConfig(),
              [0xb0, 9, value],
              GmSysex.requestConfig(),
            ],
          ]);
          driver.writes.removeRange(beforeMute, driver.writes.length);
          // A parameter report between the requested configuration and the
          // confirmation must not allow a toggle from stale configuration.
          driver.onWrite = (message) {
            driver.sources.add((
              id: 'A',
              bytes: GmSysex.reportConfig([0, 0, 0, 0]),
            ));
            driver.sources.add((
              id: 'A',
              bytes: GmSysex.reportParameter(9, 127),
            ));
          };
          await action(EditorAction.mute);
          expect(find.text('Confirm MUTE'), findsNothing);
          expect(find.text('Confirm UNMUTE'), findsNothing);
          expect(find.textContaining('mute setting again'), findsOneWidget);
        } else {
          expect(find.text('Confirm MUTE'), findsNothing);
          expect(
            find.textContaining(
              wired
                  ? 'AMP mute unavailable. Identity timed out.'
                  : 'same wired MIDI interface',
            ),
            findsOneWidget,
          );
        }
        studio.amp.receive(GmSysex.reportConfig([0, 1, 0, 0]));
        await tester.pumpAndSettle();
        expect(editor().muted, isTrue);
        studio.amp.receive([0xb0, 9, 0]);
        await tester.pumpAndSettle();
        expect(studio.amp.config!.globalMute, isTrue);
        expect(studio.amp.reportedMute, isNull);
        expect(editor().muted, isFalse);
        expect(
          driver.writes.every(
            (m) =>
                GmSysex.isReadRequest(m.bytes) || GmIdentity.isRequest(m.bytes),
          ),
          isTrue,
        );
        await action(EditorAction.memory);
        expect(editor().hardware, isFalse);
        editor().onChange(30, 127);
        await tester.pumpAndSettle();
        expect(editor().values[30], 127);
        await action(EditorAction.store);
        await action(EditorAction.memory);
        expect(editor().hardware, verified);
        expect(studio.storing, isTrue);
        if (verified) await action(EditorAction.memory);
        await action(EditorAction.store);
        expect(studio.storing, isFalse);
        await action(EditorAction.mute);
        expect(studio.muted, isTrue);
        await studio.switchConnection(true);
        await tester.pumpAndSettle();
        expect(editor().muted, isFalse);
        await action(EditorAction.mute);
        expect(editor().muted, isTrue);
        editor().onChange(57, editor().values[57] == 0 ? 127 : 0);
        await tester.pumpAndSettle();
        expect(editor().muted, isTrue);
        editor().onChange(31, 42);
        await tester.pumpAndSettle();
        expect(editor().muted, isTrue);
        await action(EditorAction.mute);
        expect(editor().muted, isFalse);
        expect(studio.muted, isTrue, reason: 'APP mute stays independent');
        await tester.pumpWidget(const SizedBox());
        await driver.sources.close();
        await driver.setup.close();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'Reading the tone keeps settings in place while power access expires',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final driver = _WiredFixture();
      final model = SimulatedAmp();
      driver.onWrite = (bytes) {
        void reply(List<int> data) =>
            driver.sources.add((id: 'A', bytes: data));
        if (GmIdentity.isRequest(bytes)) return reply(_WiredFixture.identity);
        if (GmSysex.decode(bytes).command == 0x10) {
          return reply(GmSysex.reportConfig([16, 0, 36, 1]));
        }
        reply(model.exchange(bytes));
      };
      final midi = MidiTransport(driver: driver);
      final root = Directory.systemTemp.createTempSync('openmeister-refresh-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final studio = Workstation(catalog, midi, root: root);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();
      tester
          .widget<AmpEditor>(find.byType(AmpEditor))
          .onAction(EditorAction.settings);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Live edits'));
      await tester.pumpAndSettle();
      expect(studio.amp.live, isTrue);
      final close = find.byTooltip('Close settings');
      final read = find.text('Read current tone');
      final power = find.widgetWithText(ListTile, 'Set amplifier Power Soak');
      final closePosition = tester.getCenter(close);
      final readPosition = tester.getCenter(read);
      expect(tester.widget<ListTile>(power).onTap, isNotNull);
      await tester.tap(read);
      await tester.pumpAndSettle();
      expect(studio.amp.live, isFalse);
      expect(midi.allowsSpeakerOff, isFalse);
      expect(tester.getCenter(close), closePosition);
      expect(tester.getCenter(read), readPosition);
      expect(tester.widget<ListTile>(power).onTap, isNull);
      expect(find.textContaining('No speaker cable detected'), findsNothing);

      await tester.tap(find.text('Read amp settings'));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(power).onTap, isNotNull);
      expect(tester.getCenter(close), closePosition);
      expect(
        driver.writes.every(
          (write) =>
              GmSysex.isReadRequest(write.bytes) ||
              GmIdentity.isRequest(write.bytes),
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Amp defaults apply routing or EQ directly and keep speaker output locked',
    (tester) async {
      final peer = _SettingsPeer(tester, [3, 6, 36, 0]);
      await peer.mountEditor();
      final studio = peer.studio;
      final press = peer.press;
      Future<void> settings() async {
        await peer.settings();
        await press('Edit amplifier settings');
        await press('Review amp defaults');
      }

      await settings();
      expect(find.text('Now channel 4 · Omni off'), findsOneWidget);
      expect(find.text('Recheck the speaker jack first.'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.widgetWithText(ListTile, 'Global Power Soak off'),
            )
            .enabled,
        isFalse,
      );
      await press('Back');
      await press('Cancel');
      expect(peer.sent, isNull);

      await settings();
      peer.sources.add((id: 'A', bytes: GmSysex.reportConfig([3, 6, 36, 2])));
      await press('Channel 1 · Omni on');
      expect(find.textContaining('Settings changed'), findsOneWidget);
      expect(peer.sent, isNull);

      await settings();
      await press('Channel 1 · Omni on');
      expect(find.byType(AlertDialog), findsNothing);
      expect(peer.sent, [16, 6, 36, 0]);
      expect(studio.amp.config?.bytes, [16, 6, 36, 0]);
      expect(studio.amp.channel, 1);
      expect(studio.amp.omni, isTrue);
      await settings();
      expect(
        tester
            .widget<ListTile>(
              find.widgetWithText(ListTile, 'Channel 1 · Omni on'),
            )
            .onTap,
        isNull,
      );
      await press('Global EQ off');
      expect(find.byType(AlertDialog), findsNothing);
      expect(peer.sent, [16, 6, 32, 0]);
      expect(peer.commands.where((c) => c == 0x50), hasLength(2));
      expect(studio.amp.config?.globalSoak, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Cancel preserves Live and undo, Apply rejects changed bytes or a new route',
    (tester) async {
      final driver = _WiredFixture();
      final model = SimulatedAmp();
      driver.onWrite = (message) {
        final response = GmIdentity.isRequest(message)
            ? _WiredFixture.identity
            : model.exchange(message);
        driver.sources.add((id: 'A', bytes: response));
      };
      final midi = MidiTransport(driver: driver);
      final root = Directory.systemTemp.createTempSync(
        'openmeister-heartbeat-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final studio = Workstation(catalog, midi, root: root);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();

      Future<void> press(String name) async {
        final button = find.text(name);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> editOmni() async {
        tester
            .widget<AmpEditor>(find.byType(AmpEditor))
            .onAction(EditorAction.settings);
        await tester.pumpAndSettle();
        await press('Edit amplifier settings');
        await press('Omni mode');
      }

      studio.enableLive();
      studio.edit(56, 72);
      await tester.pumpAndSettle();
      expect(studio.amp.toneRevert, isNotNull);
      driver.writes.clear();
      await editOmni();
      final baseline = studio.amp.config!;
      final baselineBytes = baseline.bytes.toList();
      final beforeHeartbeat = driver.writes.length;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(driver.writes.skip(beforeHeartbeat).map((write) => write.bytes), [
        GmSysex.requestConfig(),
      ]);
      expect(studio.amp.config, same(baseline));
      expect(studio.amp.config!.bytes, baselineBytes);
      await press('Cancel');
      expect(studio.amp.live, isTrue);
      expect(studio.amp.toneRevert, isNotNull);
      studio.amp.disableLive();

      await editOmni();
      // Change only the modified bit. Jack changes have their own recheck.
      driver.sources.add((id: 'A', bytes: GmSysex.reportConfig([0, 0, 0, 2])));
      await press('Apply changes');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Settings changed'), findsOneWidget);

      await editOmni();
      await midi.disconnect();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();
      expect(studio.amp.config!.bytes, baselineBytes);
      await press('Apply changes');
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        driver.writes.every(
          (write) =>
              GmSysex.isReadRequest(write.bytes) ||
              GmIdentity.isRequest(write.bytes),
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final changed in [false, true]) {
    testWidgets(
      'Apply waits for a settings heartbeat and checks its bytes (changed=$changed)',
      (tester) async {
        final peer = _SettingsPeer(tester, [0, 0, 0, 0]);
        await peer.mountEditor();
        await peer.settings();
        await peer.press('Edit amplifier settings');
        await peer.press('Omni mode');
        final apply = find.text('Apply changes');
        await tester.ensureVisible(apply);
        await tester.pumpAndSettle();
        await peer.holdHealthCheck();
        await tester.tap(apply);
        await tester.pump();
        expect(peer.sent, isNull);
        expect(peer.commands, [0x10]);
        peer.delaySettings = false;
        if (changed) peer.config[3] = 2;
        peer.replySettings();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        if (changed) {
          expect(peer.commands, [0x10]);
          expect(peer.sent, isNull);
          expect(peer.studio.amp.config?.omni, isFalse);
        } else {
          expect(peer.commands, [0x10, 0x10, 0x50, 0x10]);
          expect(peer.sent, [16, 0, 0, 0]);
          expect(peer.studio.amp.config?.omni, isTrue);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Send uses the staged pedal value once without a second prompt', (
    tester,
  ) async {
    final peer = _SettingsPeer(tester, [0, 0, 0, 0]);
    await peer.mountEditor(size: const Size(1024, 980));
    for (final (index, cc) in [7, 20].indexed) {
      await peer.settings();
      await peer.press('Expression pedals');
      final slider = find.byType(Slider).at(index);
      final before = peer.writes.length;
      await tester.tap(slider);
      await tester.pumpAndSettle();
      final value = tester.widget<Slider>(slider).value.round();
      expect(value, greaterThan(0));
      expect(peer.writes, hasLength(before));
      await peer.press('Send $value');
      expect(find.byType(AlertDialog), findsNothing);
      expect(peer.writes.skip(before).map((w) => w.bytes), [
        [0xb0, cc, value],
      ]);
      expect(peer.studio.amp.pedalInput(cc), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Omni, EQ and Global Power Soak apply directly after checks', (
    tester,
  ) async {
    final config = [0, 6, 36, 1];
    final peer = _SettingsPeer(tester, config);
    await peer.mountEditor();
    final studio = peer.studio;
    final midi = peer.midi;
    final press = peer.press;
    final settings = peer.settings;
    final commands = peer.commands;
    await settings();
    await press('Edit amplifier settings');
    await press('Omni mode');
    expect(commands, [0, 0x10, 0x10]);
    await press('Apply changes');
    expect(find.byType(AlertDialog), findsNothing);
    expect(peer.sent, [16, 6, 36, 0]);
    expect(commands, [
      0,
      0x10,
      0x10,
      0x10,
      0x50,
      0x10,
    ], reason: studio.amp.error);
    expect(studio.amp.omni, isTrue);
    expect(studio.amp.config?.bytes, [16, 6, 36, 1]);
    expect(find.text('AMP readback matched SETTINGS.'), findsOneWidget);

    // Without a speaker indication the mode is blocked even below the UI.
    config[3] = 0;
    await studio.amp.requestConfig();
    expect(studio.amp.panelCurrent, isFalse);
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(studio.amp.panelCurrent, isTrue);
    await settings();
    expect(
      find.textContaining('No speaker cable detected at the amp'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Global power soak'),
          )
          .onChanged,
      isNull,
    );
    final soak = studio.amp.prepareSettings(globalSoak: false);
    expect(() => midi.prepareWrite([soak.message]), throwsStateError);
    final mixed = studio.amp.prepareSettings(globalEq: false, omni: false);
    expect(() => midi.prepareWrite([mixed.message]), throwsStateError);
    expect(peer.commands.where((c) => c == 0x50), hasLength(1));
    await press('Global power amp EQ');
    expect(find.byType(AlertDialog), findsNothing);
    expect(peer.sent, [16, 6, 32, 0]);
    expect(studio.amp.config?.globalEq, isFalse);
    expect(studio.amp.config?.globalSoak, isTrue);

    await settings();
    final beforeCheck = commands.length;
    config[3] = 1;
    await press('Recheck speaker jack');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(commands.skip(beforeCheck), [0x10, 0, 0x10]);
    expect(
      find.textContaining('Speaker cable detected at the amp'),
      findsOneWidget,
    );
    // The cable indication can change while the settings panel is open.
    config[3] = 2; // Modified bit set, speaker plug bit clear.
    await press('Global power soak');
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(commands.skip(beforeCheck), [0x10, 0, 0x10, 0x10, 0, 0x10]);
    expect(midi.allowsGlobalSoak, isFalse);
    await settings();
    config[3] = 1;
    await press('Recheck speaker jack');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    await press('Global power soak');
    expect(find.byType(AlertDialog), findsNothing);
    expect(peer.commands.where((c) => c == 0x50), hasLength(3));
    expect(peer.sent, [16, 6, 0, 0]);
    expect(studio.amp.config?.globalSoak, isFalse);
    expect(midi.allowsPower, isTrue);
    await settings();
    await press('Global power soak');
    expect(find.byType(AlertDialog), findsNothing);
    expect(peer.sent, [16, 6, 32, 0]);
    expect(studio.amp.config?.globalSoak, isTrue);
    expect(peer.commands.where((c) => c == 0x50), hasLength(4));
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'Wired Store and Restore show power changes and protect reserved data',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final driver = _WiredFixture();
      final model = SimulatedAmp();
      final bank = GmSysex.decode(model.exchange(GmSysex.requestBank())).bank
          .toList();
      // APP and the AMP edit buffer start silent. Two stored slots differ.
      bank[1] = GmPreset.fromValues({...bank[1].values, 30: 62});
      bank[7] = GmPreset.fromValues({...bank[7].values, 30: 31});
      final baseline = GmSysex.reportBank(bank);
      driver.onWrite = (bytes) {
        driver.sources.add((
          id: 'A',
          bytes: GmIdentity.isRequest(bytes)
              ? _WiredFixture.identity
              : GmSysex.decode(bytes).command == 1
              ? baseline
              : model.exchange(bytes),
        ));
      };
      final midi = MidiTransport(driver: driver);
      final root = Directory.systemTemp.createTempSync('openmeister-review-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final studio = Workstation(catalog, midi, root: root);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();
      AmpEditor editor() => tester.widget<AmpEditor>(find.byType(AmpEditor));
      Future<void> waitForReview(int backups) async {
        // Catalog writes run on the filesystem outside Flutter's virtual clock.
        for (var i = 0; i < 200 && catalog.items.length <= backups; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(catalog.items.where((m) => m.backup).length, backups);
        expect(catalog.items.last.dump, baseline);
      }

      expect(midi.allowsStore, isTrue);
      expect(midi.allowsRecall, isFalse);
      editor().onAction(EditorAction.transfer);
      await waitForReview(1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Restore'), findsOneWidget);
      expect(find.text('Power Soak changes (2)'), findsOneWidget);
      expect(find.text('#2 · 1B'), findsOneWidget);
      expect(find.text('5 W → Speaker Off'), findsOneWidget);
      expect(find.text('#8 · 2D'), findsOneWidget);
      expect(find.text('1 W → Speaker Off'), findsOneWidget);
      final review = find.text('Review individual changes');
      await tester.ensureVisible(review);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      final report = tester
          .widget<ComparisonPage>(find.byType(ComparisonPage))
          .comparison;
      expect(
        report.changes
            .singleWhere((r) => r.slot == 7)
            .fields
            .map((f) => f.field),
        contains('Power Soak'),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      editor().onAction(EditorAction.store);
      await tester.pumpAndSettle();
      editor().onSelect(7);
      await waitForReview(2);
      expectSinglePrompt('Overwrite AMP slot 8?', 'Store');
      expect(find.text('Power Soak changes (1)'), findsOneWidget);
      expect(find.text('#8 · 2D'), findsOneWidget);
      expect(find.text('1 W → Speaker Off'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      editor().onSelect(6);
      await waitForReview(3);
      expectSinglePrompt('Overwrite AMP slot 7?', 'Store');
      expect(find.textContaining('Power Soak changes ('), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      // A backup from another AMP may differ only in an unknown field.
      // Even identical visible controls must not allow that byte to change.
      final otherBank = bank.toList();
      final raw = bank[0].bytes.toList();
      raw[26] ^= 1;
      otherBank[0] = GmPreset.fromBytes(raw);
      await tester.runAsync(
        () => catalog.add(fromDump(GmSysex.reportBank(otherBank), 'Other amp')),
      );
      studio.openLibrary();
      await tester.pumpAndSettle();
      editor().onAction(EditorAction.transfer);
      await waitForReview(5);
      expect(find.text('Reserved data mismatch'), findsOneWidget);
      expect(find.text('Restore'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      // A matching bank with two changed gains asks for exactly two slots.
      final matching = bank.toList();
      for (final i in [0, 127]) {
        final tone = bank[i];
        matching[i] = GmPreset.fromValues({
          ...tone.values,
          56: tone.values[56]! ^ 2,
        }, base: tone);
      }
      await tester.runAsync(
        () => catalog.add(fromDump(GmSysex.reportBank(matching), 'Two edits')),
      );
      studio.openLibrary();
      await tester.pumpAndSettle();
      editor().onAction(EditorAction.transfer);
      await waitForReview(7);
      expectSinglePrompt('Restore 2 AMP slots?', 'Restore');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        driver.writes.every(
          (m) =>
              GmSysex.isReadRequest(m.bytes) || GmIdentity.isRequest(m.bytes),
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  Future<_SettingsPeer> faceplate(WidgetTester tester) async {
    final peer = _SettingsPeer(tester, [16, 0, 0, 1], startSlot: 93);
    await peer.mountEditor(size: const Size(1024, 748));
    expect(peer.studio.amp.panelSlotHint, 93); // 24B
    expect(peer.studio.slotKnown, isFalse);
    peer.writes.clear();
    return peer;
  }

  Iterable<List<int>> changes(_SettingsPeer peer) => peer.writes
      .map((write) => write.bytes)
      .where((b) => !GmSysex.isReadRequest(b) && !GmIdentity.isRequest(b));

  Future<void> pedal(_SettingsPeer peer, String label) async {
    final tester = peer.tester;
    await tester.tap(find.bySemanticsLabel(label));
    await tester.pumpAndSettle();
    for (var i = 0; i < 30 && peer.studio.amp.busy; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.byType(PresetMenu), findsNothing);
  }

  testWidgets(
    'Copy APP to AMP 1B stores new power without changing live output',
    (tester) async {
      final peer = _SettingsPeer(tester, [16, 0, 0, 1]);
      final model = SimulatedAmp();
      final bank = GmSysex.decode(model.exchange(GmSysex.requestBank())).bank
          .toList();
      // The destination has 5 W and an unknown byte the APP copy must preserve.
      final slotB = GmPreset.fromValues({...bank[1].values, 30: 62});
      bank[1] = GmPreset.fromBytes(slotB.bytes.toList()..[26] = 5);
      final original = GmSysex.reportBank(bank);
      peer.onWrite = (bytes) {
        void reply(List<int> data) => peer.sources.add((id: 'A', bytes: data));
        if (GmIdentity.isRequest(bytes)) return reply(_WiredFixture.identity);
        final frame = GmSysex.decode(bytes);
        switch (frame.command) {
          case 0 when !frame.isEditBuffer:
            reply(GmSysex.reportPreset(frame.slot, bank[frame.slot]));
          case 1:
            reply(GmSysex.reportBank(bank));
          case 0x10:
            peer.replySettings();
          case 0x40:
            bank[frame.slot] = frame.preset;
            reply(GmSysex.reportAck(true));
          default:
            reply(model.exchange(bytes));
        }
      };
      await peer.mountEditor(size: const Size(1024, 748));
      final studio = peer.studio;
      const memory = ValueKey('memory');
      await tester.tap(find.byKey(memory));
      await tester.pumpAndSettle();
      expect(studio.hardware, isFalse);
      studio.edit(30, 93); // 20 W
      await tester.pumpAndSettle();
      final target = GmPreset.fromValues(studio.app.storeValues, base: bank[1]);
      await peer.press('STORE');
      await tester.tap(find.byKey(memory));
      await tester.pumpAndSettle();
      expect(studio.hardware && studio.storing, isTrue);

      // Catalog and transfer journal I/O run outside the widget clock.
      Future<void> waitFor(Finder text) async {
        await tester.pump();
        for (var i = 0; i < 200 && text.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(text, findsOneWidget);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.bySemanticsLabel('Preset B'));
      await waitFor(find.text('Overwrite AMP slot 2?'));
      expectSinglePrompt('Overwrite AMP slot 2?', 'Store');
      expect(find.text('#2 · 1B'), findsOneWidget);
      expect(find.text('5 W → 20 W'), findsOneWidget);
      expect(changes(peer), isEmpty);
      peer.writes.clear();
      await tester.tap(find.text('Store'));
      await waitFor(find.textContaining('All 128 slots match.'));
      expect(peer.writes.map((m) => m.bytes), [
        GmSysex.requestBank(),
        GmSysex.requestPreset(1),
        GmSysex.writePreset(1, target),
        GmSysex.requestPreset(1),
        GmSysex.requestBank(),
      ]);
      expect(bank[1].values[30], 93);
      expect(bank[1].bytes[26], 5);
      expect(studio.amp.bankDump, GmSysex.reportBank(bank));
      expect(studio.catalog.items.singleWhere((m) => m.backup).dump, original);
      expect(studio.storing, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('AMP faceplate recalls directly from the hint and staged banks', (
    tester,
  ) async {
    final peer = await faceplate(tester);
    Future<void> recall(String label, int slot) async {
      await pedal(peer, label);
      expect(changes(peer), [
        [0xc0, slot],
      ]);
      expect(peer.studio.slot, slot);
      expect(peer.studio.amp.error, isNull);
      expect(find.byType(AlertDialog), findsNothing);
      peer.writes.clear();
    }

    await recall('PRESET UP', 94);
    await recall('PRESET DOWN', 93);
    await pedal(peer, 'BANK UP');
    expect(changes(peer), isEmpty);
    expect(peer.studio.slot, 93);
    await recall('Preset D', 99); // 25D
    await pedal(peer, 'BANK DOWN');
    expect(changes(peer), isEmpty);
    await recall('PRESET DOWN', 94); // 24D minus one
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('AMP STORE stages the destination and reviews only on A–D', (
    tester,
  ) async {
    final peer = await faceplate(tester);
    await peer.press('STORE');
    expect(peer.studio.storing, isTrue);
    await pedal(peer, 'PRESET UP');
    expect(
      tester.getSemantics(find.bySemanticsLabel('Preset C')).value,
      'Pending, bank 24',
    );
    await pedal(peer, 'BANK UP');
    expect(
      tester.getSemantics(find.bySemanticsLabel('Preset C')).value,
      'Pending, bank 25',
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(changes(peer), isEmpty);
    final before = peer.studio.catalog.items.length;
    await tester.tap(find.bySemanticsLabel('Preset D'));
    await tester.pump();
    // The progress dialog is visible before the real catalog I/O completes.
    for (
      var i = 0;
      i < 200 && peer.studio.catalog.items.length == before;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(peer.studio.catalog.items.length, before + 1);
    await tester.pumpAndSettle();
    expectSinglePrompt('Overwrite AMP slot 100?', 'Store');
    await peer.press('Cancel');
    expect(changes(peer), isEmpty);
    expect(peer.studio.amp.panelSlotHint, 93);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('AMP faceplate rechecks the speaker jack before recall', (
    tester,
  ) async {
    final peer = await faceplate(tester);
    expect(peer.midi.allowsRecall, isTrue);
    peer.config[3] = 0; // Jack status changed since the editor connected.
    await pedal(peer, 'PRESET UP');
    expect(peer.midi.allowsRecall, isFalse);
    expect(changes(peer), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Explicit AMP Preview keeps panel navigation local', (
    tester,
  ) async {
    final peer = await faceplate(tester);
    await tester.tap(find.byType(AmpDisplay).first);
    await tester.pumpAndSettle();
    tester.widget<PresetMenu>(find.byType(PresetMenu)).onSelect(6);
    await tester.pumpAndSettle();
    await peer.press('Preview');
    expect(peer.studio.amp.previewing, isTrue);
    expect(peer.studio.slot, 6);
    expect(changes(peer), isEmpty);
    peer.writes.clear();
    await pedal(peer, 'PRESET UP');
    expect(peer.studio.slot, 7);
    await pedal(peer, 'BANK UP');
    await pedal(peer, 'Preset A');
    expect(peer.studio.slot, 8);
    expect(peer.studio.amp.previewing, isTrue);
    expect(peer.writes, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Hardware Store blocks a panel change during preflight', (
    tester,
  ) async {
    final peer = await faceplate(tester);
    peer.delaySettings = true;
    await tester.tap(find.bySemanticsLabel('PRESET UP'));
    await tester.pump();
    expect(peer.writes.single.bytes, GmSysex.requestConfig());
    peer.sources.add((id: 'A', bytes: [0xb0, 80, 127]));
    peer.config[2] |= 1;
    peer.replySettings();
    await tester.pumpAndSettle();
    expect(changes(peer), isEmpty);
    expect(peer.midi.storeArmed, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Compare reads only the reported slot and restores a Monitor edit',
    (tester) async {
      final peer = _SettingsPeer(tester, [16, 0, 0, 1]);
      await peer.mountEditor(size: const Size(1024, 748));
      final studio = peer.studio;
      final amp = studio.amp;
      expect(studio.compareTarget, 0);
      expect(studio.slotKnown, isFalse);
      expect(amp.rawBank, isEmpty);
      final before = amp.rawValues;
      studio.editNativeLevel(56, 139);
      studio.editDelayTime(111);
      final draft = amp.rawValues;
      final history = amp.toneRevert;
      final items = studio.catalog.items.length;
      final identity = peer.midi.verifiedIdentity;
      expect(identity, isNotNull);
      peer.writes.clear();
      await peer.press('COMPARE');
      expect(peer.writes.single.bytes, GmSysex.requestPreset(0));
      expect(studio.comparing, isTrue);
      expect(studio.slotKnown, isFalse);
      expect(studio.comparisonSlot, 0);
      expect(studio.changed, containsAll([56, 4]));
      expect(studio.rawValues[56], 0);
      expect(amp.rawValues, draft);
      expect(amp.rawBank, isEmpty);
      expect(studio.catalog.items, hasLength(items));
      expect(peer.midi.verifiedIdentity, same(identity));
      expect(find.textContaining('Bad state'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PresetMenu), findsNothing);
      expect(
        tester
            .widgetList<AmpDisplay>(find.byType(AmpDisplay))
            .map((d) => d.text),
        containsAll(['COMPARE 1A', 'STORED PRESET 1']),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(studio.comparing, isTrue);
      await peer.press('COMPARE');
      expect(studio.comparing, isFalse);
      expect(studio.comparisonSlot, isNull);
      expect(studio.rawValues, draft);
      expect(amp.toneRevert!.preview, history!.preview);
      await amp.revertTone(amp.toneRevert!);
      expect(amp.rawValues, before);
      expect(peer.writes.every((m) => GmSysex.isReadRequest(m.bytes)), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Verified model displays the panel address without authorizing a slot',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final root = Directory.systemTemp.createTempSync('panel-hint-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final driver = _WiredFixture();
      final midi = MidiTransport(driver: driver);
      final studio = Workstation(catalog, midi, root: root);
      final tone = GmPreset.fromBytes(List.filled(32, 0));
      var hint = 1;
      void receive(List<int> bytes) =>
          driver.sources.add((id: 'A', bytes: bytes));
      driver.onWrite = (bytes) => receive(
        GmIdentity.isRequest(bytes)
            ? _WiredFixture.identity
            : GmSysex.decode(bytes).command == 0x10
            ? GmSysex.reportConfig([16, 0, 36, 0])
            : GmSysex.reportPreset(hint, tone, editBuffer: true),
      );
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();
      List<String> lcd() => tester
          .widgetList<AmpDisplay>(find.byType(AmpDisplay))
          .map((display) => display.text)
          .toList();
      expect(lcd(), containsAll(['AMP 1B', '1', '2']));
      expect(studio.slotKnown, isFalse);
      expect(studio.original, isNull);
      expect(studio.compareTarget, 1);
      final editor = tester.widget<AmpEditor>(find.byType(AmpEditor));
      editor.onAction(EditorAction.storeHold);
      await tester.pumpAndSettle();
      expect(studio.storing, isFalse);
      expect(driver.writes, hasLength(3));
      expect(editor.globalEq, isTrue);
      expect(editor.globalSoak, isTrue);
      receive(_WiredFixture.identity);
      await tester.pumpAndSettle();
      expect(find.text('Extra identity reply'), findsOneWidget);
      expect(midi.allowsMute, isFalse);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Deluxe 40 connected'), findsOneWidget);
      expect(midi.allowsMute, isTrue);
      expect(studio.amp.live, isFalse);
      expect(driver.writes.skip(3).map((m) => m.bytes), [
        GmSysex.requestEditBuffer(),
        GmIdentity.request(),
      ]);
      receive(GmSysex.reportPreset(3, tone, editBuffer: true));
      await tester.pumpAndSettle();
      expect(lcd(), contains('SLOT UNKNOWN'));
      hint = 93;
      await studio.amp.refresh();
      await tester.pumpAndSettle();
      expect(lcd(), containsAll(['AMP 24B', '24', '94']));
      expect(
        tester
            .widgetList<AmpControl>(find.byType(AmpControl))
            .where(
              (c) =>
                  c.label.startsWith('Preset ') && c.value == 'Reported by amp',
            )
            .map((c) => c.label),
        ['Preset B'],
      );
      expect(studio.slotKnown, isFalse);
      expect(
        tester
            .widgetList<AmpControl>(find.byType(AmpControl))
            .where(
              (c) => c.label.startsWith('Preset ') && c.value == 'Selected',
            ),
        isEmpty,
      );
      hint = 127;
      await studio.amp.refresh();
      await tester.pumpAndSettle();
      expect(lcd(), containsAll(['AMP 32D', '32', '128']));
      receive([0xc0, 4]);
      receive(GmSysex.reportPreset(4, tone));
      await tester.pumpAndSettle();
      expect(studio.amp.panelSlotHint, isNull);
      expect(studio.slotKnown, isTrue);
      expect(studio.slot, 4);
      await midi.disconnect();
      await tester.pumpAndSettle();
      expect(studio.amp.panelSlotHint, isNull);
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
  );

  testWidgets(
    'An unnumbered panel cannot imply a stored slot or overwrite target',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final driver = FakeMidiDriver();
      final amp = SimulatedAmp();
      driver.onWrite = (message) =>
          driver.sources.add((id: 'A', bytes: amp.exchange(message)));
      final midi = MidiTransport(driver: driver);
      final root = Directory.systemTemp.createTempSync('openmeister-unknown-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final studio = Workstation(catalog, midi, root: root);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await studio.amp.requestBank();
      await tester.pumpAndSettle();
      final displays = tester.widgetList<AmpDisplay>(find.byType(AmpDisplay));
      expect(displays.first.number, isNull);
      expect(
        displays.map((lcd) => lcd.text),
        containsAll(['CURRENT TONE', 'SLOT UNKNOWN']),
      );
      expect(displays.where((lcd) => lcd.text == '--').length, 2);
      expect(studio.original, isNull);
      expect(studio.changed, isEmpty);
      expect(studio.compareTarget, isNull);
      final before = studio.amp.rawValues;
      await tester.tap(find.text('COMPARE'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a preset to compare'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel comparison'));
      await tester.pumpAndSettle();
      expect(studio.comparing, isFalse);
      await tester.tap(find.text('COMPARE'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(studio.comparisonSlot, 1);
      expect(studio.comparing, isTrue);
      expect(studio.slotKnown, isFalse);
      expect(studio.amp.rawValues, before);
      expect(studio.rawValues, studio.amp.rawBank[1]);
      expect(studio.arm, throwsStateError);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Bad state'), findsNothing);
      await tester.tap(find.text('COMPARE'));
      await tester.pumpAndSettle();
      expect(studio.comparing, isFalse);
      expect(studio.rawValues, before);
      expect(studio.original, isNull);
      expect(driver.writes, hasLength(2));
      final hold = await tester.startGesture(
        tester.getCenter(find.text('STORE')),
      );
      await tester.pump(const Duration(milliseconds: 3100));
      await hold.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('AMP slot unknown'), findsOneWidget);
      expect(studio.storing, isFalse);
      expect(driver.writes.length, 2);
      await tester.tap(find.byType(AmpDisplay).first);
      await tester.pumpAndSettle();
      expect(tester.widget<PresetMenu>(find.byType(PresetMenu)).slot, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PresetMenu), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Recall 1'), findsNothing);
      expect(find.textContaining('Preview only'), findsOneWidget);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(studio.slotKnown, isTrue);
      expect(studio.slot, 0);
      studio.compare();
      await studio.amp.refresh();
      await tester.pumpAndSettle();
      expect(studio.slotKnown, isFalse);
      expect(studio.comparing, isFalse);
      expect(
        driver.writes.every((m) => GmSysex.isReadRequest(m.bytes)),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
  );

  testWidgets(
    'Wired power applies directly, rechecks the jack and retains the recall prompt',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final driver = _WiredFixture();
      var slot = 0;
      var power = 0;
      var plugged = true;
      final sent = <List<int>>[];
      driver.onWrite = (bytes) {
        void reply(List<int> message) =>
            driver.sources.add((id: 'A', bytes: message));
        if (GmIdentity.isRequest(bytes)) return reply(_WiredFixture.identity);
        if (bytes.first == 0xf0) {
          final request = GmSysex.decode(bytes);
          if (request.command == 0x10) {
            return reply(GmSysex.reportConfig([16, 0, 36, plugged ? 1 : 0]));
          }
          if (request.command != 0 || !request.isEditBuffer) {
            throw StateError('Unexpected read during output review');
          }
          final data = List.filled(32, 0)..[31] = power << 4;
          return reply(
            GmSysex.reportPreset(
              slot,
              GmPreset.fromBytes(data),
              editBuffer: true,
            ),
          );
        }
        sent.add(bytes);
        if (bytes.first == 0xc0) {
          slot = bytes.last;
        } else {
          if (bytes.length != 3 || bytes.first != 0xb0 || bytes[1] != 30) {
            throw StateError('Unexpected command during output review');
          }
          power = bytes.last ~/ 31;
        }
      };
      final root = Directory.systemTemp.createTempSync('wired-output-');
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = Catalog(root: root);
      await tester.runAsync(catalog.open);
      final midi = MidiTransport(driver: driver);
      final studio = Workstation(catalog, midi, root: root);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      await midi.refresh();
      await midi.connect('A', 'A');
      await tester.pumpAndSettle();
      AmpEditor editor() => tester.widget<AmpEditor>(find.byType(AmpEditor));
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> checkReadback() async {
        for (var i = 0; i < 30 && studio.amp.busy; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
        expect(studio.amp.error, isNull);
        expect(find.byType(AlertDialog), findsNothing);
      }

      expect(midi.allowsRecall, isTrue);
      final knob = find.byKey(const ValueKey('cc-30'));
      await tester.drag(knob, const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      studio.edit(21, 45);
      await tester.pumpAndSettle();
      await tester.tap(knob);
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsOneWidget);
      await press('Cancel');
      expect(studio.amp.values[21], 45);
      expect(editor().onRevert, isNotNull);
      editor().onSelect(6);
      await tester.pumpAndSettle();
      expect(find.text('Preview'), findsOneWidget);
      expectSinglePrompt('AMP slot 7', 'Recall 7');
      expect(find.textContaining('2C on MIDI channel 1'), findsOneWidget);
      await press('Cancel');
      expect(studio.amp.values[21], 45);
      expect(sent, isEmpty);

      // A level offered when the picker opened can become unavailable.
      await tester.tap(knob);
      await tester.pumpAndSettle();
      plugged = false;
      await tester.tap(find.widgetWithText(SimpleDialogOption, '5 W'));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(sent, isEmpty);
      editor().onSelect(6);
      await tester.pumpAndSettle();
      expect(find.text('Recall 7'), findsNothing);
      await press('Cancel');
      expect(studio.amp.values[21], 45);
      expect(studio.amp.panelCurrent, isFalse);
      await press('GLOBAL SETTINGS');
      await press('Read current tone');
      await press('Set amplifier Power Soak');
      expect(find.widgetWithText(SimpleDialogOption, '5 W'), findsNothing);
      await press('Speaker Off');
      await checkReadback();
      expect(sent, [
        [0xb0, 30, 0],
      ]);

      plugged = true;
      await studio.amp.requestConfig();
      expect(midi.allowsPower, isFalse);
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(midi.allowsPower, isTrue);
      await tester.tap(knob);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SimpleDialogOption, '20 W'));
      await tester.pumpAndSettle();
      await checkReadback();
      expect(studio.amp.values[30], 93);
      await press('5 W');
      await checkReadback();
      expect(studio.amp.values[30], 62);
      editor().onSelect(6);
      await tester.pumpAndSettle();
      expectSinglePrompt('AMP slot 7', 'Recall 7');
      await press('Recall 7');
      await checkReadback();
      expect(studio.amp.slot, 6);
      expect(sent, [
        [0xb0, 30, 0],
        [0xb0, 30, 93],
        [0xb0, 30, 62],
        [0xc0, 6],
      ]);
      await tester.pumpWidget(const SizedBox());
      await driver.sources.close();
      await driver.setup.close();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final size in [const Size(320, 568), const Size(1024, 748)]) {
    testWidgets(
      'Recall at $size needs one explicit choice and survives cancel',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final driver = FakeMidiDriver();
        final amp = SimulatedAmp();
        driver.onWrite = (message) =>
            driver.sources.add((id: 'A', bytes: amp.exchange(message)));
        final midi = MidiTransport.rehearsal(driver: driver);
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('gh-ui'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final catalog = Catalog(root: root);
        await tester.runAsync(catalog.open);
        final studio = Workstation(catalog, midi, root: root);
        await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pumpAndSettle();
        final commands = driver.writes.where(
          (m) => !GmSysex.isReadRequest(m.bytes),
        );
        Future<void> press(String name) async {
          final button = find.text(name);
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        Future<void> open() async {
          tester.widget<AmpEditor>(find.byType(AmpEditor)).onSelect(6);
          await tester.pumpAndSettle();
          expectSinglePrompt('AMP slot 7', 'Recall 7');
          expect(find.text('Preview'), findsOneWidget);
          expect(commands, isEmpty);
        }

        await open();
        await press('Cancel');
        await open();
        await press('Recall 7');
        expect(find.byType(AlertDialog), findsNothing);
        expect(commands.single.bytes, [0xc0, 6]);
        expect(studio.amp.slot, 6);
        await tester.pumpWidget(const SizedBox());
        await driver.sources.close();
        await driver.setup.close();
      },
    );
  }
}
