import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/storage/display_preferences.dart';
import 'package:openmeister40/storage/storage.dart';

void main() {
  Object? root;
  setUp(() async {
    if (kIsWeb) {
      // Only use the fresh origin provided by the browser test runner.
      final store = LocalStore('preferences');
      expect((await store.readAll()).containsKey('display.json'), isFalse);
      addTearDown(() => store.remove('display.json'));
    } else {
      final dir = await Directory.systemTemp.createTemp(
        'openmeister40-settings-',
      );
      root = dir;
      addTearDown(() => dir.delete(recursive: true));
    }
  });

  test('values default on and the latest choice survives a restart', () async {
    final prefs = DisplayPreferences(root: root);
    await prefs.open();
    expect(prefs.showValues, isTrue);
    await Future.wait([prefs.setShowValues(true), prefs.setShowValues(false)]);
    final next = DisplayPreferences(root: root);
    await next.open();
    expect(next.showValues, isFalse);
  });

  test('future preference versions are never replaced', () async {
    final store = LocalStore('preferences', root: root);
    const record = '{"version":2,"anotherOption":1}';
    await store.put('display.json', record);
    final prefs = DisplayPreferences(root: root);
    await expectLater(prefs.open(), throwsFormatException);
    await expectLater(prefs.setShowValues(false), throwsStateError);
    expect((await store.readAll())['display.json'], record);
  });

  for (final existing in [false, true]) {
    test(
      'stale preference save preserves an upgrade (existing: $existing)',
      () async {
        final store = LocalStore('preferences', root: root);
        if (existing) {
          await store.put('display.json', '{"version":1,"showValues":true}');
        }
        final prefs = DisplayPreferences(root: root);
        await prefs.open();
        const upgraded = '{"version":2,"anotherOption":1}';
        await store.put('display.json', upgraded);
        await expectLater(prefs.setShowValues(false), throwsStateError);
        await expectLater(prefs.open(), throwsFormatException);
        await expectLater(prefs.setShowValues(false), throwsStateError);
        expect((await store.readAll())['display.json'], upgraded);
      },
    );
  }

  test('reopen after a conflict retains same-version additions', () async {
    final store = LocalStore('preferences', root: root);
    await store.put('display.json', '{"version":1}');
    final prefs = DisplayPreferences(root: root);
    await prefs.open();
    const updated = '{ "version": 1, "newOption": 42 }';
    await store.put('display.json', updated);
    await expectLater(prefs.setShowValues(false), throwsStateError);
    expect((await store.readAll())['display.json'], updated);
    await prefs.open();
    await prefs.setShowValues(false);
    expect(jsonDecode((await store.readAll())['display.json']!), {
      'version': 1,
      'newOption': 42,
      'showValues': false,
    });
  });
}
