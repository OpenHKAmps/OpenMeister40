import 'package:flutter/widgets.dart' show StringCharacters;

/// Suggest a distinct label without adding another date to a backup title.
/// Names remain editable. Record identity always comes from the catalog.
String availableTitle(String title, Iterable<String> existing) {
  final used = existing.toSet();
  if (!used.contains(title)) return title;
  for (var copy = 1; ; copy++) {
    final candidate = generatedTitle(title, suffix: ' ($copy)');
    if (!used.contains(candidate)) return candidate;
  }
}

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
