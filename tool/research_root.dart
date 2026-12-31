import 'dart:io';

/// Resolve the private input/output root for command-line tools launched
/// from this repository. Reading the setting does not create a directory.
Directory researchRoot({Map<String, String>? environment}) {
  final path = (environment ?? Platform.environment)['OPENMEISTER_RESEARCH'];
  return Directory(path == null || path.isEmpty ? '.research' : path);
}

/// Allocate a unique capture directory. Never reuse an existing capture.
Directory newProbeCapture(String prefix) {
  final root = Directory.fromUri(researchRoot().uri.resolve('probe/'));
  root.createSync(recursive: true);
  return root.createTempSync(prefix);
}
