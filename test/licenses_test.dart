import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/main.dart' as app;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('startup registers each complete project notice once', (
    tester,
  ) async {
    // Stop startup at the catalog boundary. This exercises the real entry
    // point without opening a library, discovering MIDI or requiring plugins.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => null,
    );
    app.main();
    await tester.pumpAndSettle();
    expect(find.textContaining('Cannot open memories'), findsOneWidget);
    await tester.runAsync(() async {
      // Test bindings skip automatic license registration. Inspect the generated
      // native asset directly, then check the supplemental registry entries.
      final data = await rootBundle.load('NOTICES.Z');
      final notices = utf8.decode(gzip.decode(Uint8List.sublistView(data)));
      final project = File('LICENSE').readAsStringSync().trim();
      expect(project.allMatches(notices), hasLength(1));
      expect(notices, contains('openmeister40\n\n$project'));

      const extra = {
        'Storage adapters': 'lib/storage/LICENSE',
        'HughAndKettle (capture fixtures)': 'docs/capture-notice.txt',
      };
      String normalize(String text) =>
          text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final entries = await LicenseRegistry.licenses.toList();
      for (final notice in extra.entries) {
        final expected = File(notice.value).readAsStringSync().trim();
        expect(notices, isNot(contains(expected)));
        final matches = entries.where((entry) {
          final text = entry.paragraphs.map((p) => p.text).join(' ');
          return normalize(text) == normalize(expected);
        });
        expect(matches.single.packages, contains(notice.key));
      }
    });
  });
}
