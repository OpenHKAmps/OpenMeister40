@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/text_bank.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/incoming.dart';

import '../tool/windows_documents.dart' show documentInputs;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.openhkamp.openmeister40/documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Future<ByteData?> deliver(Object? args, {String method = 'open'}) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        null,
      );
  Future<ByteData?> open(String name, Uint8List bytes) =>
      deliver({'name': name, 'bytes': bytes});

  final archive40 = emptyLibrary('Set • 40').encode();
  final text40 = TextBank.encode(emptyLibrary('40'));
  final single = TextBank.encodePreset(emptyPreset().copyWith(name: 'Solo'));
  late Catalog deluxe;
  late IncomingMemories receiver40;
  final banks = documentInputs();
  final bank40 = banks.entries
      .singleWhere((e) => e.key.endsWith('40.SyX'))
      .value;
  final bank36 = banks.entries
      .singleWhere((e) => e.key.endsWith('36.SyX'))
      .value;
  late Directory root;
  final notices = <String>[];
  final requests = <String>[];
  setUp(() async {
    notices.clear();
    requests.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    root = await Directory.systemTemp.createTemp('openmeister-docs-');
    deluxe = Catalog(root: root);
    receiver40 = IncomingMemories();
    messenger.setMockMethodCallHandler(channel, (call) async {
      requests.add(call.method);
      return null;
    });
    await deluxe.open();
  });

  tearDown(() async {
    receiver40.dispose();
    deluxe.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    await root.delete(recursive: true);
  });

  test(
    'Windows Deluxe batch appends in order across errors and duplicates',
    () async {
      final active = deluxe.current;
      receiver40.start(deluxe, notices.add);
      receiver40.start(deluxe, notices.add);
      await Future.wait([
        open('a.GM40Memory', archive40),
        open('broken.gm40memory', Uint8List.fromList([1, 2, 3])),
        open('Duo.夜.GM40', text40),
        deliver('Cannot read document', method: 'error'),
        open('Single.gmp', single),
        open('Amp.SYX', bank40),
        open('a.gm40memory', archive40),
      ]);
      expect(requests, ['ready']);
      expect(notices, [
        contains('Set • 40'),
        contains('Cannot import'),
        contains('Duo.夜'),
        'Cannot read document',
        contains('Single'),
        contains('Amp'),
        contains('Set • 40'),
      ]);
      expect(deluxe.current, same(active));
      await deluxe.open();
      expect(deluxe.index, 0);
      expect(deluxe.items.map((m) => m.library.name), [
        active.library.name,
        'Set • 40',
        'Duo.夜',
        'Single',
        'Amp',
        'Set • 40 (1)',
      ]);
      expect(deluxe.items[3].library.presets.first.name, 'Solo');
      expect(deluxe.items[4].backup, isTrue);
      expect(deluxe.items[4].dump, bank40);
    },
  );

  test('Windows rejects malformed or mislabelled documents', () async {
    receiver40.start(deluxe, notices.add);
    final data = archive40;
    const ext = 'gm40memory';
    final valid = 'Title.$ext';
    final malformed = [
      null,
      data,
      valid,
      {},
      {'bytes': data},
      {'name': valid},
      {
        'name': valid,
        'bytes': [1, 2],
      },
      {'name': valid, 'bytes': data, 'path': 'unwanted'},
      for (final name in [
        null,
        1,
        '',
        '.$ext',
        '/$valid',
        '..\\$valid',
        'C:$valid',
        '\u0000$valid',
        'Title.txt',
        'Title.syx',
        'Title.gm36memory',
      ])
        {'name': name, 'bytes': data},
    ];
    for (final args in malformed) {
      await deliver(args);
    }
    await open(valid, Uint8List(0));
    await open(valid, bank40);
    await open('Wrong.syx', bank36);
    await open('Wrong.gm36', text40);
    await open(valid, Uint8List(4 * 1024 * 1024 + 1));
    expect(notices.last, contains('4 MiB'));
    expect(notices, hasLength(malformed.length + 5));
    expect(notices, everyElement(contains('Cannot import')));
    expect(deluxe.items, hasLength(1));
    await open(valid, data);
    expect(notices.last, startsWith('Imported'));
  });
  test(
    'stale handlers cannot import queued files or remove replacements',
    () async {
      expect(await open('Title.syx', bank40), isNull);
      receiver40.start(deluxe, notices.add);
      final queued = open('Title.syx', bank40);
      receiver40.dispose();
      receiver40.start(deluxe, notices.add);
      await queued;
      expect(notices, isEmpty);
      expect(deluxe.items, hasLength(1));
      final replacement = IncomingMemories()..start(deluxe, notices.add);
      addTearDown(replacement.dispose);
      receiver40.dispose();
      await open('Live.gm40memory', archive40);
      expect(deluxe.items, hasLength(2));
      replacement.dispose();
      expect(await open('Late.gm40memory', archive40), isNull);
      expect(deluxe.items, hasLength(2));
      expect(notices, hasLength(1));
    },
  );
}
