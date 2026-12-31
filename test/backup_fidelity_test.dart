import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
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
  test(
    'selection keeps single exports unchanged and rejects an empty list',
    () {
      final bank = Memory(emptyLibrary('Solo'));
      expect(() => encodeMemorySelection([]), throwsArgumentError);
      final one = encodeMemoryBundle([bank]);
      expect(one.name, 'Solo.gm40memory');
      expect(one.data, encodeMemoryDocument(bank).data);
      expect(memoryExportFile(one).mimeType, 'application/gm40remote');
    },
  );

  test(
    'multi-export preserves order and produces only portable libraries',
    () async {
      final input = [
        Memory(emptyLibrary('Twin')),
        fromDump(
          _bank(),
          'Twin',
          capture: BankCapture('Simulator', DateTime.utc(2026)),
        ),
        Memory(emptyLibrary('../set/file')),
        Memory(emptyLibrary('..\\set/file')),
        Memory(emptyLibrary('音楽🎸' * 120).copyWith(readOnly: true)),
      ];
      final selection = encodeMemorySelection(input);
      final output = await compute(encodeMemoryBundle, input);
      expect(memoryExportFile(output).mimeType, 'application/zip');
      final files = ZipDecoder().decodeBytes(output.data, verify: true);
      expect(files.length, input.length);
      expect(files.map((e) => e.name), selection.map((e) => e.name));
      expect(
        files.map((file) => file.name.toLowerCase()).toSet(),
        hasLength(input.length),
      );
      for (final (i, file) in files.indexed) {
        expect(file.name, startsWith('0${i + 1} - '));
        expect(file.name, endsWith('.gm40memory'));
        expect(file.name, isNot(contains(RegExp(r'[/\\]'))));
        expect(utf8.encode(file.name).length, lessThanOrEqualTo(255));
        expect(file.content, input[i].library.encode());
        final copy = decodeMemoryDocument(file.content, file.name);
        expect(copy.library.name, input[i].library.name);
        expect(copy.library.readOnly, input[i].library.readOnly);
        expect(copy.dump, isNull);
        expect(copy.capture, isNull);
      }
      expect(input[1].dump, _bank());
    },
  );

  test(
    'long export names protect extensions, copy tags and archive metadata',
    () {
      final prefix = '🎸' * 450;
      final title = '$prefix • 2026-12-27T10:11:12.345678';
      final original = fromDump(_bank(), title);
      final archive = encodeMemoryDocument(original);
      expect(
        decodeMemoryDocument(archive.data, archive.name).library.name,
        title,
      );
      for (final document in [
        archive,
        encodeMemoryDocument(original, raw: true),
        encodeMemoryDocument(original, textBank: true),
        encodeMemoryDocument(original, singleSlot: 2),
      ]) {
        expect(utf8.encode(document.name).length, lessThanOrEqualTo(255));
        expect(document.name, contains(' • 2026-12-27T10_11_12.345678.'));
        expect(document.name, isNot(contains('�')));
      }
      final first = encodeMemoryDocument(fromDump(_bank(), '$prefix A (1)'));
      final second = encodeMemoryDocument(fromDump(_bank(), '$prefix B (1)'));
      expect(first.name, endsWith(' (1).gm40memory'));
      expect(first.name, isNot(second.name));
      expect(
        encodeMemoryDocument(fromDump(_bank(), 'NUL')).name,
        '_NUL.gm40memory',
      );
      expect(
        encodeMemoryDocument(fromDump(_bank(), ' ')).name,
        'Memory.gm40memory',
      );
    },
  );

  test('only the GM40 archive uses the official share type', () async {
    final memory = fromDump(_bank(), 'Encore.gm40memory');
    final archive = memoryExportFile(encodeMemoryDocument(memory));
    expect(archive.mimeType, 'application/gm40remote');
    expect(await archive.readAsBytes(), memory.library.encode());
    for (final document in [
      encodeMemoryDocument(memory, raw: true),
      encodeMemoryDocument(memory, textBank: true),
      encodeMemoryDocument(memory, singleSlot: 127),
    ]) {
      final file = memoryExportFile(document);
      expect(file.mimeType, 'application/octet-stream');
      expect(await file.readAsBytes(), document.data);
    }
  });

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
