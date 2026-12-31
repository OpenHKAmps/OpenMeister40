import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

/// Deliberately populate the reserved bytes as well as low bits invisible to CC.
Uint8List _bank() => GmSysex.reportBank([
  for (var i = 0; i < 128; i++)
    GmPreset.fromBytes(
      List.filled(32, 0)
        ..[1] = i
        ..[26] = i
        ..[29] = 127 - i
        ..[30] = 127,
    ),
]);

void main() {
  test('backup owns immutable bytes before and after serialization', () {
    final bytes = _bank();
    final source = decodeMemoryDocument(bytes, 'Capture.SYX');
    bytes.fillRange(0, bytes.length, 0);
    for (final memory in [source, Memory.parse(source.serialize())]) {
      expect(memory.backup, isTrue);
      expect(() => memory.dump![10] = 0, throwsUnsupportedError);
      final exported = encodeMemoryDocument(memory, raw: true);
      expect(exported.name, 'Capture.syx');
      expect(exported.data, _bank());
      expect(() => exported.data[10] = 0, throwsUnsupportedError);
    }
  });

  test('reject mismatched tones even with a recomputed record digest', () {
    final source = fromDump(_bank(), 'Capture');
    final other = GmSysex.decode(_bank()).bank.toList();
    other.last = other.first;
    final record = jsonDecode(source.serialize().split('\n').last) as Map;
    record['sysex'] = base64Encode(GmSysex.reportBank(other));
    final payload = jsonEncode(record);
    final digest = sha256.convert(utf8.encode(payload));
    expect(() => Memory.parse('$digest\n$payload'), throwsFormatException);
    expect(() => Memory(source.library, dump: _bank()), throwsFormatException);
    expect(
      () => Memory(source.library, backup: true, dump: GmSysex.requestBank()),
      throwsFormatException,
    );
  });

  test('APP formats preserve values but cannot stand in for raw reports', () {
    final source = fromDump(_bank(), 'Capture');
    for (final text in [true, false]) {
      final doc = encodeMemoryDocument(source, textBank: text);
      expect(doc.name, text ? 'Capture.gm40' : 'Capture.gm40memory');
      final app = decodeMemoryDocument(doc.data, doc.name);
      expect(app.backup, isFalse);
      expect(app.dump, isNull);
      expect(() => encodeMemoryDocument(app, raw: true), throwsStateError);
      final original = GmSysex.decode(_bank()).bank;
      for (final (slot, preset) in app.library.presets.indexed) {
        expect(preset.toSysex(), original[slot].values);
        expect(
          GmPreset.fromValues(preset.toSysex()).bytes,
          isNot(original[slot].bytes),
        );
      }
    }
  });

  test('malformed or partial documents do not become backups', () {
    for (final bytes in [
      Uint8List(0),
      _bank()..[127] ^= 1,
      _bank().sublist(0, 4107),
      GmSysex.requestBank(),
      GmSysex.reportConfig([0, 0]),
    ]) {
      expect(
        () => decodeMemoryDocument(bytes, 'Backup.syx'),
        throwsFormatException,
      );
    }
  });
}
