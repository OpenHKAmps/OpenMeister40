@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

import '../tool/windows_documents.dart';

void main() {
  late Directory root;
  late Directory inputs;
  late Directory support;

  setUp(() {
    root = Directory.systemTemp.createTempSync('openmeister-test ');
    inputs = Directory('${root.path}/startup files');
    support = Directory('${root.path}/profile');
    createInputs(inputs);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('Refuses an existing directory and notices changed input bytes', () {
    expect(() => createInputs(inputs), throwsStateError);
    verifyInputs(inputs);
    final sysex = inputs.listSync().whereType<File>().first;
    final bytes = sysex.readAsBytesSync();
    bytes.last ^= 1;
    sysex.writeAsBytesSync(bytes);
    expect(() => verifyInputs(inputs), throwsStateError);
  });

  test(
    'Deluxe startup verification requires the original active record',
    () async {
      final catalog = Catalog(root: support);
      addTearDown(catalog.dispose);
      await catalog.open();
      expect(() => verifyDocuments(inputs, support), throwsStateError);
      for (final entry in documentInputs().entries) {
        try {
          if (entry.key.startsWith('05 ')) {
            expect(() => verifyDocuments(inputs, support), throwsStateError);
          }
          final memory = decodeMemoryDocument(entry.value, entry.key);
          await catalog.add(memory, activate: false);
        } on FormatException {
          continue;
        }
      }
      verifyDocuments(inputs, support);
      expect(catalog.items, hasLength(3));
      expect(catalog.items.last.backup, isTrue);
      await catalog.select(1);
      expect(() => verifyDocuments(inputs, support), throwsStateError);
    },
  );
}
