@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

/// Run explicitly with `flutter test tool/generate_icons_test.dart`.
/// The full-bleed launcher artwork is stored beside this generator.
/// Only the platform-sized icons are bundled with the application.
enum _Shape { opaque, maskable, rounded, mac }

Future<void> _write(String path, Uint8List bytes) async {
  final destination = File(path);
  await destination.parent.create(recursive: true);
  await destination.writeAsBytes(bytes);
}

void main() {
  testWidgets('Generate OpenMeister launcher icons', (tester) async {
    await tester.runAsync(() async {
      final codec = await instantiateImageCodec(
        await File('tool/openmeister40-icon.png').readAsBytes(),
      );
      final source = (await codec.getNextFrame()).image;
      codec.dispose();
      addTearDown(source.dispose);
      expect(source.width, source.height);
      expect(source.width, greaterThanOrEqualTo(1024));
      final cache = <(int, _Shape), Uint8List>{};
      Future<Uint8List> icon(int size, _Shape shape) async {
        return cache[(size, shape)] ??= await _render(source, size, shape);
      }

      Future<void> png(String path, int size, _Shape shape) async {
        final data = await icon(size, shape);
        final header = ByteData.sublistView(data);
        expect(header.getUint32(16), size);
        expect(header.getUint32(20), size);
        if (shape == _Shape.opaque) expect(data[25], 2);
        await _write(path, data);
      }

      for (final platform in ['ios', 'macos']) {
        final base = '$platform/Runner/Assets.xcassets/AppIcon.appiconset';
        final contents = jsonDecode(
          await File('$base/Contents.json').readAsString(),
        );
        for (final item in contents['images']) {
          final points = double.parse(item['size'].split('x').first);
          final scale = int.parse(item['scale'].split('x').first);
          await png(
            '$base/${item['filename']}',
            (points * scale).round(),
            platform == 'ios' ? _Shape.opaque : _Shape.mac,
          );
        }
      }

      for (final density in const {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192,
      }.entries) {
        await png(
          'android/app/src/main/res/mipmap-${density.key}/ic_launcher.png',
          density.value,
          _Shape.rounded,
        );
      }
      await png(
        'linux/desktop/org.openhkamp.openmeister40.png',
        512,
        _Shape.rounded,
      );
      await png('web/favicon.png', 32, _Shape.rounded);
      for (final size in [192, 512]) {
        await png('web/icons/Icon-$size.png', size, _Shape.rounded);
        await png('web/icons/Icon-maskable-$size.png', size, _Shape.maskable);
      }

      final layers = <int, Uint8List>{};
      for (final size in [16, 24, 32, 48, 64, 128, 256]) {
        layers[size] = await icon(size, _Shape.rounded);
      }
      await _write('windows/runner/resources/app_icon.ico', _ico(layers));
    });
  });
}

Future<Uint8List> _render(Image source, int size, _Shape shape) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(size / 1024);
  canvas.translate(512, 512);
  if (shape == _Shape.mac) canvas.scale(.82);
  final bounds = Rect.fromCenter(
    center: Offset.zero,
    width: 1024,
    height: 1024,
  );
  final rounded = shape == _Shape.rounded || shape == _Shape.mac;
  final plate = RRect.fromRectAndRadius(
    bounds,
    Radius.circular(rounded ? 220 : 0),
  );
  if (shape == _Shape.mac) {
    canvas.drawRRect(
      plate.shift(const Offset(0, 22)),
      Paint()
        ..color = const Color(0x90000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 25),
    );
  }
  canvas.save();
  canvas.clipRRect(plate);
  // Maskable launchers can crop everything outside the central 80%.
  // Keep the LED within that circle and extend the dark plate to the edges.
  if (shape == _Shape.maskable) {
    final scale = bounds.width * .88 / source.width;
    final edge = ImageShader(
      source,
      TileMode.clamp,
      TileMode.clamp,
      Float64List.fromList([
        scale,
        0,
        0,
        0,
        0,
        scale,
        0,
        0,
        0,
        0,
        1,
        0,
        bounds.left * .88,
        bounds.top * .88,
        0,
        1,
      ]),
      filterQuality: FilterQuality.medium,
    );
    canvas.drawRect(bounds, Paint()..shader = edge);
    edge.dispose();
  } else {
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
  canvas.restore();

  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  picture.dispose();
  try {
    if (shape == _Shape.opaque) {
      final pixels = await image.toByteData(
        format: ImageByteFormat.rawStraightRgba,
      );
      return _rgbPng(size, Uint8List.sublistView(pixels!));
    }
    final png = await image.toByteData(format: ImageByteFormat.png);
    return Uint8List.sublistView(png!);
  } finally {
    image.dispose();
  }
}

/// Windows supports a directory of embedded PNGs. The one-byte size field
/// encodes 256 as zero. Offsets are measured from the start of the file.
Uint8List _ico(Map<int, Uint8List> layers) {
  final directory = ByteData(6 + 16 * layers.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, layers.length, Endian.little);
  var offset = directory.lengthInBytes;
  var entry = 6;
  for (final layer in layers.entries) {
    final side = layer.key % 256;
    directory
      ..setUint8(entry, side)
      ..setUint8(entry + 1, side)
      ..setUint16(entry + 4, 1, Endian.little)
      ..setUint16(entry + 6, 32, Endian.little)
      ..setUint32(entry + 8, layer.value.length, Endian.little)
      ..setUint32(entry + 12, offset, Endian.little);
    offset += layer.value.length;
    entry += 16;
  }
  final result = BytesBuilder()..add(directory.buffer.asUint8List());
  layers.values.forEach(result.add);
  return result.takeBytes();
}

/// Apple's store artwork must have no alpha channel. Flutter emits RGBA PNGs
/// even for an opaque plate. Encode just RGB scanlines with a Sub filter and
/// dart:io's zlib instead of requiring an extra asset conversion package.
Uint8List _rgbPng(int size, Uint8List rgba) {
  final result = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String tag, List<int> bytes) {
    final data = [...ascii.encode(tag), ...bytes];
    var crc = 0xffffffff;
    for (final byte in data) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0);
      }
    }
    result
      ..add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List())
      ..add(data)
      ..add((ByteData(4)..setUint32(0, crc ^ 0xffffffff)).buffer.asUint8List());
  }

  final header = ByteData(13)
    ..setUint32(0, size)
    ..setUint32(4, size)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', header.buffer.asUint8List());
  final rows = Uint8List(size * (size * 3 + 1));
  var pos = 0;
  for (var y = 0; y < size; y++) {
    rows[pos++] = 1;
    for (var x = 0; x < size; x++) {
      final pixel = (size * y + x) * 4;
      if (rgba[pixel + 3] != 255) throw StateError('Unexpected transparency');
      for (var c = 0; c < 3; c++) {
        rows[pos++] = rgba[pixel + c] - (x == 0 ? 0 : rgba[pixel + c - 4]);
      }
    }
  }
  chunk('IDAT', zlib.encode(rows));
  chunk('IEND', const []);
  return result.takeBytes();
}
