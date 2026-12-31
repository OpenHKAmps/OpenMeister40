@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/amp_display.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:material_ui/material_ui.dart';

/// The SDK supplies the Apache-licensed Roboto test family. Explicitly load
/// both weights to avoid platform font fallback and Flutter's Ahem boxes.
Future<void> _loadFonts() async {
  final packageConfig = jsonDecode(
    await File('.dart_tool/package_config.json').readAsString(),
  );
  final sdk = Directory.fromUri(Uri.parse(packageConfig['flutterRoot']));
  final loader = FontLoader('FixtureRoboto');
  for (final weight in ['Regular', 'Medium']) {
    final font = File(
      '${sdk.path}/engine/src/flutter/txt/third_party/fonts/Roboto-$weight.ttf',
    );
    loader.addFont(font.readAsBytes().then(ByteData.sublistView));
  }
  await loader.load();
  // Render the external-link icon in Info with the same font as the app.
  final icons = File(
    '${sdk.path}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  await (FontLoader(
    'MaterialIcons',
  )..addFont(icons.readAsBytes().then(ByteData.sublistView))).load();
}

/// A synthetic bank exercises all control types without relying on iPad assets,
/// manufacturer libraries, platform fonts, a MIDI port or the network.
Widget _editor(Key key) => RepaintBoundary(
  key: key,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      fontFamily: 'FixtureRoboto',
      platform: TargetPlatform.iOS,
      brightness: Brightness.dark,
    ),
    home: AmpEditor(
      libraryName: 'Workshop',
      names: List.generate(128, (i) => 'Sound ${i + 1}')..[37] = 'Night Signal',
      author: 'Studio A',
      slot: 37,
      hardware: false,
      values: {
        ...defaultValues,
        1: 78,
        4: 39,
        12: 80,
        26: 32,
        28: 45,
        29: 29,
        30: 62,
        31: 84,
        52: 127,
        53: 127,
        56: 88,
        57: 30,
        63: 127,
        64: 127,
      },
      delayRaw8: 78,
      onAction: (_) {},
      onSelect: (_) {},
      onRename: (_) {},
      onChange: (_, _) {},
    ),
  ),
);

/// Average absolute RGB error per channel. Ignore the always-opaque alpha.
/// Small tiles keep a missing indicator from disappearing in an average over
/// the whole panel. The tolerance allows minor antialiasing differences.
double _worstTile(Uint8List actual, Uint8List baseline, int width, int height) {
  const tile = 32;
  double worst = 0;
  for (var top = 0; top < height; top += tile) {
    final bottom = math.min(top + tile, height);
    for (var left = 0; left < width; left += tile) {
      final right = math.min(left + tile, width);
      var error = 0;
      for (var y = top; y < bottom; y++) {
        for (
          var offset = 4 * (y * width + left);
          offset < 4 * (y * width + right);
          offset += 4
        ) {
          for (var c = 0; c < 3; c++) {
            error += (actual[offset + c] - baseline[offset + c]).abs();
          }
        }
      }
      worst = math.max(worst, error / (3 * (right - left) * (bottom - top)));
    }
  }
  return worst;
}

Future<Uint8List> _bytes(ui.Image frame, ui.ImageByteFormat format) async {
  final result = await frame.toByteData(format: format);
  return Uint8List.sublistView(result!);
}

Future<void> _check(GlobalKey key, String name) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final frame = await boundary.toImage();
  // Identical Roboto files produce different text edges on Linux and macOS.
  // Keep the same tile threshold for both hosts, including small indicators.
  final directory = Platform.isLinux ? 'test/goldens/linux' : 'test/goldens';
  final golden = File('$directory/$name.png');
  try {
    if (autoUpdateGoldenFiles) {
      await golden.parent.create(recursive: true);
      await golden.writeAsBytes(await _bytes(frame, ui.ImageByteFormat.png));
      return;
    }
    final codec = await ui.instantiateImageCodec(await golden.readAsBytes());
    final expected = (await codec.getNextFrame()).image;
    codec.dispose();
    try {
      expect((frame.width, frame.height), (expected.width, expected.height));
      final actualRgb = await _bytes(frame, ui.ImageByteFormat.rawRgba);
      final expectedRgb = await _bytes(expected, ui.ImageByteFormat.rawRgba);
      final error = _worstTile(
        actualRgb,
        expectedRgb,
        frame.width,
        frame.height,
      );
      if (error > 3.0) {
        final failure = File('build/visual_failures/$name.png');
        await failure.parent.create(recursive: true);
        await failure.writeAsBytes(await _bytes(frame, ui.ImageByteFormat.png));
        fail(
          'Largest 32px tile RGB error was ${error.toStringAsFixed(2)}. '
          'Review ${failure.path} against ${golden.path}.',
        );
      }
    } finally {
      expected.dispose();
    }
  } finally {
    frame.dispose();
  }
}

void main() {
  test('A missing small LED cannot hide in the full-frame average', () {
    final dark = Uint8List(128 * 128 * 4);
    final lit = Uint8List.fromList(dark);
    for (var y = 8; y < 20; y++) {
      for (var x = 8; x < 20; x++) {
        lit[4 * (y * 128 + x)] = 255;
      }
    }
    expect(_worstTile(lit, dark, 128, 128), greaterThan(3.0));
    expect(_worstTile(lit, lit, 128, 128), 0);
  });

  testWidgets(
    'Landscape faceplate, value overlays and compact controls retain their appearance',
    (tester) async {
      await tester.runAsync(_loadFonts);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(1024, 748));
      final key = GlobalKey();
      await tester.pumpWidget(_editor(key));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => _check(key, 'editor_help'));
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AmpDisplay).first);
      await tester.pumpAndSettle();
      await tester.runAsync(() => _check(key, 'editor_picker'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.runAsync(() => _check(key, 'editor_landscape'));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      await tester.runAsync(() => _check(key, 'editor_compact'));
    },
  );
}
