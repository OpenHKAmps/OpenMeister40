import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/incoming.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.openhkamp.openmeister40/documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> deliver(String method, Object arguments) async {
    final payload = channel.codec.encodeMethodCall(
      MethodCall(method, arguments),
    );
    await messenger.handlePlatformMessage(channel.name, payload, null);
  }

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.android,
  ]) {
    test(
      'Open files in order and preserve active draft on ${platform.name}',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'gm40-incoming-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final catalog = Catalog(root: directory);
        await catalog.open();
        final initial = catalog.current;
        final messages = <String>[];
        final incoming = IncomingMemories();
        var ready = false;
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() {
          incoming.dispose();
          messenger.setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = null;
        });
        messenger.setMockMethodCallHandler(channel, (call) async {
          ready = call.method == 'ready';
          return null;
        });
        incoming.start(catalog, messages.add);
        await Future.wait([
          deliver('open', emptyLibrary('Rhythm').encode()),
          deliver('open', Uint8List.fromList([1, 2])),
          deliver('open', emptyLibrary('Lead').encode()),
        ]);
        expect(ready, isTrue);
        expect(catalog.items.skip(1).map((m) => m.library.name), [
          'Rhythm',
          'Lead',
        ]);
        expect(catalog.current, same(initial));
        expect(messages[1], contains('Cannot import'));
        final bank = GmSysex.reportBank(
          List.filled(128, GmPreset.fromBytes(List.filled(32, 0))),
        );
        await deliver('open', Uint8List.fromList(bank));
        expect(catalog.items.last.backup, isTrue);
        expect(catalog.items.last.dump, bank);
        await deliver('open', Uint8List(4 * 1024 * 1024 + 1));
        expect(messages.last, contains('4 MiB'));
        await deliver('error', 'File not available');
        expect(messages.last, 'File not available');
        final reopened = Catalog(root: directory);
        await reopened.open();
        expect(reopened.library.name, initial.library.name);
        expect(reopened.items, hasLength(4));
      },
    );
  }
}
