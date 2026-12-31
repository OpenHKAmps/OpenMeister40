@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/comparison.dart';
import 'package:openmeister40/midi/driver.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

import 'analyze_probe.dart' as analyzer;

/// Opt-in only. Reuse the exact bytes checked against the complete manifest,
/// event sequence and paired reads. Do not disclose the input path on failure.
Uint8List _readCapture() {
  final path = Platform.environment['OPENMEISTER_PROBE'];
  if (path == null || path.isEmpty) {
    fail('Set OPENMEISTER_PROBE to a probe run.');
  }
  try {
    final replies = analyzer.verifiedProbeReplies(Directory(path));
    return Uint8List.fromList(replies['bank1']!);
  } catch (_) {
    fail('Expected a complete verified probe with matching bank reports.');
  }
}

/// No native driver or network callbacks are available to this workstation.
class _OfflineDriver extends Fake implements MidiDriver {}

void main() {
  test('verified pair survives APP and backup lifecycles offline', () async {
    final bytes = _readCapture();
    final bank = GmSysex.decode(bytes).bank;
    final root = await Directory.systemTemp.createTemp('openmeister-check-');
    addTearDown(() => root.delete(recursive: true));
    Future<Catalog> reopen() async {
      final catalog = Catalog(root: root);
      addTearDown(catalog.dispose);
      await catalog.open();
      expect(catalog.warnings.isEmpty, isTrue);
      return catalog;
    }

    // Avoid printing any raw buffers or values, including on test failures.
    void checkTones(Memory memory) {
      expect(memory.library.presets.length, 128);
      for (final (i, preset) in memory.library.presets.indexed) {
        expect(
          mapEquals(preset.toSysex(), bank[i].values),
          isTrue,
          reason: 'APP projection changed a known field',
        );
      }
    }

    Future<void> checkBackup(Memory memory) async {
      checkTones(memory);
      expect(memory.backup, isTrue);
      final doc = encodeMemoryDocument(memory, raw: true);
      expect(doc.name.endsWith('.syx'), isTrue);
      expect(listEquals(doc.data, bytes), isTrue);
      final file = File.fromUri(root.uri.resolve('roundtrip.syx'));
      await file.writeAsBytes(doc.data, flush: true);
      final imported = decodeMemoryDocument(await file.readAsBytes(), doc.name);
      expect(listEquals(imported.dump, bytes), isTrue);
      expect(encodeMemoryDocument(imported, raw: true).name, doc.name);
      expect(
        BankComparison.frames(
          bytes,
          imported.dump!,
          target: 'Backup',
        ).changes.isEmpty,
        isTrue,
      );
    }

    final original = decodeMemoryDocument(bytes, 'Offline');
    final initial = await reopen();
    await initial.add(original, activate: false);
    expect(initial.index, 0);
    await initial.select(1);
    final catalog = await reopen();
    expect(catalog.locked, isTrue);
    await expectLater(catalog.save(emptyLibrary('Rejected')), throwsStateError);
    await expectLater(catalog.archive(catalog.index), throwsStateError);
    await checkBackup(catalog.current);

    final studio = Workstation(
      catalog,
      MidiTransport(
        driver: _OfflineDriver(),
        openWireless: (_, _) => throw UnsupportedError('offline'),
        scanWireless: (_) => throw UnsupportedError('offline'),
      ),
      root: root,
    );
    addTearDown(studio.dispose);
    expect(studio.hardware, isFalse);
    expect(listEquals(studio.transferData, bytes), isTrue);
    await studio.backup();
    await checkBackup(catalog.items.last);

    final archive = encodeMemoryDocument(original);
    final app = decodeMemoryDocument(archive.data, archive.name);
    checkTones(app);
    expect(app.dump, isNull);
    expect(() => encodeMemoryDocument(app, raw: true), throwsStateError);
    final text = encodeMemoryDocument(original, textBank: true);
    checkTones(decodeMemoryDocument(text.data, text.name));
    final single = encodeMemoryDocument(original, singleSlot: 127);
    final imported = decodeMemoryDocument(single.data, single.name);
    expect(
      mapEquals(imported.library.presets.first.toSysex(), bank.last.values),
      isTrue,
    );

    await catalog.add(app);
    studio.openLibrary();
    for (final (index, preset) in bank.indexed) {
      studio.recall(index);
      expect(mapEquals(studio.rawValues, preset.values), isTrue);
    }
    // Re-encoding with a source record must preserve every reserved bit.
    // A standalone APP archive has no such record.
    final projected = GmSysex.decode(studio.transferData).bank;
    for (final (i, preset) in projected.indexed) {
      expect(mapEquals(preset.values, bank[i].values), isTrue);
      final merged = GmPreset.fromValues(preset.values, base: bank[i]);
      expect(listEquals(merged.bytes, bank[i].bytes), isTrue);
    }
    await studio.rename(name: 'Offline • Ω', author: 'Test');
    await studio.store(127);
    await studio.backup();
    final saved = await reopen();
    expect(saved.library.activePresetNumber, 127);
    expect(saved.library.presets.last.name, 'Offline • Ω');
    expect(saved.library.presets.last.author, 'Test');
    checkTones(saved.current);
    expect(saved.items.last.backup, isTrue);
    expect(saved.items.last.dump, isNull);
    checkTones(saved.items.last);
    final updated = encodeMemoryDocument(saved.items.last);
    final copy = decodeMemoryDocument(updated.data, updated.name);
    checkTones(copy);
    expect(copy.library.activePresetNumber, 127);
    expect(copy.library.presets.last.name, 'Offline • Ω');
    expect(copy.library.presets.last.author, 'Test');
    // Edit just one APP knob on the independent copy, then remove that
    // copy. Its recovery record should retain that edit and nothing else.
    final last = saved.library.presets.last;
    final gain = last.values[56]! < 64 ? 127 : 0;
    await saved.store(127, last.copyWith(values: {56: gain}));
    await saved.archive(saved.index);
    final finalCatalog = await reopen();
    expect(finalCatalog.items.where((m) => m.dump != null).length, 2);
    for (final item in finalCatalog.items.where((m) => m.dump != null)) {
      await checkBackup(item);
    }
    final recovery = finalCatalog.items.last;
    expect(recovery.backup && recovery.dump == null, isTrue);
    for (final (i, preset) in recovery.library.presets.indexed) {
      final expected = {
        ...bank[i].values,
        if (i == 127) 56: gain == 127 ? 255 : 0,
      };
      expect(mapEquals(preset.toSysex(), expected), isTrue);
    }
    expect(studio.midi.counts.value, (received: 0, sent: 0));
  });
}
