@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/simulated_amp.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/remote.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_midi_driver.dart';

/// Synthetic same-port device. Only the driver is replaced. Identity, Live
/// policy, preflight and the final panel read use production code.
class _Peer extends FakeMidiDriver {
  final model = SimulatedAmp();
  List<int> config = [0, 0, 0, 1];
  bool revokeDuringRead = false;
  bool delaySettings = false;

  _Peer() {
    onWrite = (message) {
      if (GmIdentity.isRequest(message)) {
        identify();
      } else if (message.first == 0xf0 &&
          GmSysex.decode(message).command == 0x10) {
        if (revokeDuringRead) identify();
        if (!delaySettings) emit(GmSysex.reportConfig(config));
      } else {
        emit(model.exchange(message));
      }
    };
  }

  void emit(List<int> bytes) => sources.add((id: 'A', bytes: bytes));
  void identify() => emit([
    0xf0,
    0x7e,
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
    ...'TEST'.codeUnits,
    0xf7,
  ]);
  List<List<int>> get sent => writes.map((w) => w.bytes).toList();

  @override
  Future<List<MidiPort>> discover() async => [
    MidiPort(
      'A',
      'Synthetic',
      canReceive: true,
      canSend: true,
      wired: true,
      connected: opened.contains('A'),
    ),
  ];
}

enum _Result { close, globalEq, compact, revoked, replaced, revokedDuringRead }

void main() {
  testWidgets(
    'Live Revert and Redo use only edited controls on the verified route',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final dir = Directory.systemTemp.createTempSync('wired-revert-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final catalog = Catalog(root: dir);
      await tester.runAsync(catalog.open);
      final peer = _Peer();
      final midi = MidiTransport(driver: peer);
      final studio = Workstation(catalog, midi, root: dir);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      try {
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pumpAndSettle();
        expect(studio.hardware, isTrue);
        studio.enableLive();
        // A physical knob adjustment before the first editor change must survive.
        peer.emit(peer.model.exchange([0xb0, 29, 38]));
        await tester.pumpAndSettle();
        studio.edit(29, 80);
        studio.edit(29, 81);
        peer.emit(peer.model.exchange([0xb0, 21, 12]));
        await tester.pumpAndSettle();
        peer.writes.clear();
        await tester.tap(find.text('REVERT'));
        await tester.pumpAndSettle();
        expect(peer.sent, [GmSysex.writeParameter(29, 76)]);
        expect(studio.amp.values[21], 12);
        await tester.tap(find.text('REDO'));
        await tester.pumpAndSettle();
        // CC81 maps to native step 163 in the synthetic peer.
        expect(peer.sent.last, GmSysex.writeParameter(29, 163));
        expect(peer.sent, hasLength(2));
        final pending = studio.amp.toneRevert!;
        studio.amp.disableLive();
        expect(studio.amp.toneRevert, isNull);
        await expectLater(studio.amp.revertTone(pending), throwsStateError);
        expect(peer.sent, hasLength(2));
      } finally {
        await tester.pumpWidget(const SizedBox());
        catalog.dispose();
        await peer.sources.close();
        await peer.setup.close();
      }
    },
  );

  for (final (level, toggle) in [(1, 52), (28, 53), (29, 54)]) {
    testWidgets(
      'Level $level knob enables a bypassed effect once without MIDI feedback',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('wired-reverb-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final catalog = Catalog(root: dir);
        await tester.runAsync(catalog.open);
        final peer = _Peer();
        final midi = MidiTransport(driver: peer);
        final studio = Workstation(catalog, midi, root: dir);
        await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
        try {
          await midi.refresh();
          await midi.connect('A', 'A');
          await tester.pumpAndSettle();
          studio.enableLive();
          peer.writes.clear();
          peer.emit(peer.model.exchange([0xb0, toggle, 0]));
          peer.emit(peer.model.exchange([0xb0, level, 40]));
          await tester.pumpAndSettle();
          expect(peer.sent, isEmpty);
          expect(studio.values[toggle], 0);
          final knob = tester
              .widget<AmpEditor>(find.byType(AmpEditor))
              .onChange;
          knob(level, 41);
          knob(level, 42);
          await tester.pumpAndSettle();
          expect(peer.sent, [
            [0xb0, level, 41],
            [0xb0, toggle, 127],
            [0xb0, level, 42],
          ]);
          expect(studio.values[toggle], 127);
          peer.writes.clear();
          await tester.tap(find.text('REVERT'));
          await tester.pumpAndSettle();
          expect(peer.sent, [
            GmSysex.writeParameter(level, 80),
            [0xb0, toggle, 0],
          ]);
          expect(studio.values[toggle], 0);
          await tester.tap(find.text('REDO'));
          await tester.pumpAndSettle();
          expect(studio.values[toggle], 127);
          knob(level, 0);
          await tester.pumpAndSettle();
          expect(peer.sent.last, [0xb0, toggle, 0]);
          expect(studio.values[toggle], 0);
        } finally {
          await tester.pumpWidget(const SizedBox());
          catalog.dispose();
          await peer.sources.close();
          await peer.setup.close();
        }
      },
    );
  }

  for (final result in _Result.values) {
    testWidgets('Direct wired APP audition • ${result.name}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final dir = Directory.systemTemp.createTempSync('wired-audition-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final catalog = Catalog(root: dir);
      await tester.runAsync(catalog.open);
      final peer = _Peer();
      final midi = MidiTransport(driver: peer);
      final studio = Workstation(catalog, midi, root: dir);
      await tester.pumpWidget(MaterialApp(home: Remote(studio: studio)));
      try {
        await midi.refresh();
        await midi.connect('A', 'A');
        await tester.pumpAndSettle();
        expect(midi.verifiedIdentity?.firmware, 'TEST');
        studio.openLibrary(0);
        for (final edit in {
          12: 96,
          26: 80,
          29: 34,
          24: 13,
          25: 19,
          30: 124,
        }.entries) {
          studio.edit(edit.key, edit.value);
        }
        studio.editDelayTime(107);
        final tone = Map.of(studio.app.values);
        expect(studio.hardware, isFalse);
        expect(studio.amp.live, isFalse);

        Future<void> press(String name) async {
          final control = find.text(name);
          await tester.ensureVisible(control);
          await tester.pumpAndSettle();
          await tester.tap(control);
          await tester.pumpAndSettle();
        }

        tester
            .widget<AmpEditor>(find.byType(AmpEditor))
            .onAction(EditorAction.settings);
        await tester.pumpAndSettle();
        expect(find.text('Audition APP slot 1'), findsNothing);
        // Load a stale, local EQ setting. A successful audition must disregard it.
        await press('Read amp settings');
        expect(studio.amp.config?.globalEq, isFalse);
        peer.writes.clear();
        await press('Live edits');
        final audition = find.text('Audition APP slot 1');
        expect(audition, findsOneWidget);
        expect(peer.sent, isEmpty);

        if (result == _Result.close) {
          await tester.tap(find.byTooltip('Close settings'));
          await tester.pumpAndSettle();
          expect(studio.hardware, isFalse);
          expect(peer.sent, isEmpty);
          return;
        }
        if (result == _Result.revoked || result == _Result.replaced) {
          // Delay Audition's own preflight. The command must stay bound to
          // the original connection even if the same port returns.
          final original = midi.verifiedIdentity;
          await tester.ensureVisible(audition);
          await tester.pumpAndSettle();
          peer.delaySettings = true;
          await tester.tap(audition);
          await tester.pump();
          expect(studio.amp.readingSettings, isTrue);
          expect(peer.sent, [GmSysex.requestConfig()]);
          peer.delaySettings = false;
          if (result == _Result.revoked) {
            peer.identify(); // An extra responder revokes the original check.
            peer.emit(GmSysex.reportConfig(peer.config));
            await tester.pumpAndSettle();
            expect(midi.verifiedIdentity, isNull);
            expect(studio.hardware, isFalse);
          } else {
            await midi.disconnect();
            await midi.connect('A', 'A');
            await tester.pumpAndSettle();
            expect(midi.verifiedIdentity, isNot(same(original)));
            expect(midi.verifiedIdentity?.firmware, 'TEST');
            studio.enableLive();
            await tester.pumpAndSettle();
            expect(studio.amp.canAudition, isTrue);
          }
          expect(
            peer.sent.every(
              (m) => GmSysex.isReadRequest(m) || GmIdentity.isRequest(m),
            ),
            isTrue,
          );
          expect(find.byType(AlertDialog), findsNothing);
          return;
        }
        peer.config = result == _Result.compact ? [0, 0] : [0, 0, 4, 1];
        peer.revokeDuringRead = result == _Result.revokedDuringRead;
        await press('Audition APP slot 1');
        expect(find.byType(AlertDialog), findsNothing);
        if (result == _Result.globalEq) {
          // Exact transcript excludes PC, CC30, CC24/25, Store and any retries.
          const order = [
            31,
            57,
            56,
            64,
            21,
            22,
            23,
            12,
            26,
            1,
            4,
            27,
            28,
            29,
            52,
            53,
            54,
            55,
            63,
          ];
          expect(peer.sent, [
            GmSysex.requestConfig(),
            for (final cc in order)
              if (cc == 4)
                GmSysex.writeParameter(4, 107)
              else if (nativeLevelFields.contains(cc))
                GmSysex.writeParameter(cc, studio.app.rawValues[cc]!)
              else
                [0xb0, cc, cc == 12 ? 116 : tone[cc]!],
            GmSysex.requestEditBuffer(),
            GmIdentity.request(),
          ]);
          expect(studio.hardware, isTrue);
          expect(studio.amp.values[29], 34);
          expect(studio.amp.rawValues[4], 107);
          expect(studio.amp.panelCurrent, isTrue);
          expect(studio.amp.live, isFalse);
          expect(midi.verifiedIdentity?.firmware, 'TEST');
        } else {
          expect(studio.hardware, isFalse);
          expect(peer.sent, [GmSysex.requestConfig()]);
          expect(
            find.textContaining(
              result == _Result.compact
                  ? 'Read full AMP settings'
                  : 'AMP changed',
            ),
            findsOneWidget,
          );
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        catalog.dispose();
        await peer.sources.close();
        await peer.setup.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
