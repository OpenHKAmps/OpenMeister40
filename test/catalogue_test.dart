@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/catalogue.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/ui/memories.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../tool/verify_factory_reference.dart' show referenceBytes;

void main() {
  test('factory comparison preserves native bit depth and packs the gate', () {
    for (final gate in [0, 1]) {
      final levels = [for (var i = 0; i < 13; i++) (i * 21 + 3) & 255];
      final preset = GmPreset.fromBytes([
        for (final level in levels) ...[level >> 7, level & 127],
        0,
        0,
        0,
        0,
        gate,
        0x45,
      ]);
      expect(referenceBytes(preset), [
        ...levels,
        0,
        0,
        gate == 1 ? 0xc5 : 0x45,
      ]);
    }
  });

  test(
    'catalogue matches independently pinned manufacturer links and hashes',
    () {
      final expected = File('tool/gm40_sources.txt').readAsLinesSync();
      expect(
        artistBanks.map((bank) => '${bank.digest} ${bank.url}'),
        unorderedEquals(expected),
      );
      expect(artistBanks.map((bank) => bank.digest).toSet(), hasLength(13));
    },
  );

  test(
    'streams a bank without redirects and validates identity and size',
    () async {
      final bytes = emptyLibrary('Example').encode();
      final bank = ArtistBank(
        'Example',
        'example.gm40memory',
        sha256.convert(bytes).toString(),
        0,
        bytes.length,
      );
      final progress = <double>[];
      final client = MockClient.streaming((request, _) async {
        expect(request.url.host, 'hughes-and-kettner.com');
        expect(request.followRedirects, isFalse);
        expect(request.method, 'GET');
        return http.StreamedResponse(
          Stream.fromIterable([bytes.sublist(0, 10), bytes.sublist(10)]),
          200,
        );
      });
      final library = await bank.download(client, progress.add);
      expect(library.name, 'Example');
      expect(progress, [10 / bytes.length, 1.0]);
      expect(
        () => bank.verify(Uint8List.fromList(bytes)..[40] ^= 1),
        throwsFormatException,
      );
      for (final reply in [
        http.Response('', 302),
        http.Response.bytes([...bytes, 0], 200),
        http.Response.bytes([1], 200),
      ]) {
        await expectLater(
          bank.download(MockClient((_) async => reply), (_) {}),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'catalogue entries remain inactive, immutable and unique after restart',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'openmeister40-catalogue-',
      );
      addTearDown(() => root.delete(recursive: true));
      final catalog = Catalog(root: root);
      await catalog.open();
      final initial = catalog.current;
      final reference = Memory(emptyLibrary('Read only'));
      final digest = artistBanks.first.digest;
      await catalog.addReference(reference, digest);
      expect(catalog.current, same(initial));
      expect(catalog.hasReference(digest), isTrue);
      final reopened = Catalog(root: root);
      await reopened.open();
      expect(reopened.hasReference(digest), isTrue);
      await expectLater(
        reopened.addReference(reference, digest),
        throwsStateError,
      );
      await reopened.select(1);
      expect(reopened.locked, isTrue);
      await expectLater(
        reopened.save(emptyLibrary('Replace')),
        throwsStateError,
      );
      await expectLater(reopened.archive(1), throwsStateError);
      expect(reopened.items, hasLength(2));
    },
  );

  test('catalogue backup retains the original capture when reopened', () async {
    final root = await Directory.systemTemp.createTemp('openmeister40-backup-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = Catalog(root: root);
    await catalog.open();
    final library = emptyLibrary('Capture');
    final capture = GmSysex.reportBank([
      for (final slot in library.presets) GmPreset.fromValues(slot.toSysex()),
    ]);
    await catalog.addReference(
      Memory(library, backup: true, dump: capture),
      sha256.convert(capture).toString(),
    );
    final reopened = Catalog(root: root);
    await reopened.open();
    expect(reopened.items.last.backup, isTrue);
    expect(reopened.items.last.dump, capture);
    expect(reopened.index, 0);
  });

  testWidgets('compact catalogue requires explicit action for any download', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = Catalog();
    await tester.pumpWidget(MaterialApp(home: Memories(catalog: catalog)));
    await tester.tap(find.byTooltip('Preset catalogue'));
    await tester.pumpAndSettle();
    expect(find.text('Factory presets'), findsOneWidget);
    await tester.tap(find.text('Grave Digger'));
    await tester.pumpAndSettle();
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Choose file'), findsOneWidget);
    expect(catalog.items, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
