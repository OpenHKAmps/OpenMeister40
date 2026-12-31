@TestOn('vm')
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/session/amp_session.dart';

import 'research_root.dart';

/// Explicit opt-in integration suite. Run with
/// flutter test tool/rehearse_artist_banks_test.dart
/// with the pinned files under libraries/ in the private research root.
void main() {
  final root = researchRoot();
  final manifest = File('tool/gm40_sources.txt').readAsLinesSync();
  for (final entry in manifest) {
    final parts = entry.split(' ');
    final name = Uri.parse(parts.last).pathSegments.last;
    test('simulate import, restore, recall, edit and rollback of $name', () {
      final bytes = File('${root.path}/libraries/$name').readAsBytesSync();
      expect(sha256.convert(bytes).toString(), parts.first);
      final artist = Gm40Library.decode(bytes);
      final expected = [for (final preset in artist.presets) preset.toSysex()];
      final dump = AmpSession.encodeBank(expected);
      final session = AmpSession()..simulate();
      addTearDown(session.dispose);
      final before = session.bankDump!;
      session.restore(dump);
      expect(session.bankDump, dump);
      for (final (slot, raw) in expected.indexed) {
        session.select(slot);
        expect(session.rawValues, raw, reason: 'slot $slot');
        expect(
          session.values,
          containsPair(56, artist.presets[slot].values[56]),
        );
        final exported = Gm40Preset.fromSysex(session.rawValues);
        expect(
          exported.toSysex(),
          raw,
          reason: 'slot $slot after format conversion',
        );
      }
      final index = artist.activePresetNumber;
      session.select(index);
      final gain = session.values[56]! < 64 ? 127 : 0;
      session.edit(56, gain);
      session.store(index);
      expect(session.compare(dump), [index]);
      expect(session.rawBank[index], {
        ...expected[index],
        56: gain == 127 ? 255 : 0,
      });
      session.restore(before);
      expect(session.bankDump, before);
    });
  }
}
