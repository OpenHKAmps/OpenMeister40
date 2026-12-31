/// Re-export private test banks into a separate folder. Run via
/// tool/verify_gm40.py, which independently checks the keyed archives.
library;

import 'dart:io';

import 'package:openmeister40/library/codec.dart';

void main(List<String> args) {
  final output = Directory(args.first);
  if (!output.existsSync() || output.listSync().isNotEmpty) {
    throw ArgumentError('Expected an empty output directory');
  }
  for (final source in args.skip(1)) {
    final file = File(source);
    final library = Gm40Library.decode(file.readAsBytesSync());
    final copy = library.copyWith(
      presets: [
        for (final preset in library.presets)
          preset.copyWith(values: preset.values),
      ],
    );
    File.fromUri(output.uri.resolve(file.uri.pathSegments.last))
        .writeAsBytesSync(copy.encode());
  }
}
