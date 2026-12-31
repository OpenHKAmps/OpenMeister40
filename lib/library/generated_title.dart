import 'package:flutter/widgets.dart' show StringCharacters;

/// Reserve archive space for a generated label, preserving whole graphemes.
/// The source title itself remains unchanged.
String generatedTitle(String name, {String prefix = '', String suffix = ''}) {
  final budget = 1024 - prefix.length - suffix.length;
  if (name.length <= budget) return '$prefix$name$suffix';
  if (budget < 1) throw ArgumentError('Generated label exceeds archive limit');
  final title = StringBuffer();
  for (final cluster in name.characters) {
    if (title.length + cluster.length >= budget) break;
    title.write(cluster);
  }
  return '$prefix$title…$suffix';
}
