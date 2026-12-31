/// Shared parser for GrandMeister plain text preset blocks.
///
/// These files are unrelated to Apple's binary .gm40memory archives.
/// See docs/text-bank.md for supported fields and validation policy.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'archive.dart';

/// Slot order follows the number field. Input order need not match it.
/// Every tone must declare the complete parameter set before import.
abstract final class TextRecords {
  // File spelling and serialization order in both published example banks.
  // Values are raw 8-bit parameters or canonical selectors, never MIDI CCs.
  static const _controls = {
    'modIntensity': 1,
    'powerSoak': 30,
    'delayTime': 4,
    'channelType': 31,
    'noiseGate': 63,
    'channelBoost': 64,
    'bass': 21,
    'mid': 22,
    'treble': 23,
    'modType': 12,
    'resonance': 24,
    'presence': 25,
    'delayFeedback': 27,
    'volume': 57,
    'delayLevel': 28,
    'gain': 56,
    'reverb': 29,
    'fxLoop': 55,
  };

  static const _maxBytes = 4 * 1024 * 1024;

  static String content(List<int> bytes) {
    if (bytes.length > _maxBytes) {
      throw const FormatException('GrandMeister text file exceeds 4 MiB');
    }
    return utf8.decode(bytes);
  }

  static List<ArchivePreset> decode(String source) {
    final records = <int, ArchivePreset>{};
    for (final block in _blocks(source)) {
      final slot = _number(block, 'number', min: 1, max: 128);
      if (records.containsKey(slot)) {
        throw FormatException('Duplicate GrandMeister slot $slot');
      }
      records[slot] = _preset(block);
    }
    if (records.length != 128) {
      throw const FormatException('Expected all 128 GrandMeister slots');
    }
    return [for (var n = 1; n <= 128; n++) records[n]!];
  }

  /// A .gmp file can include its original position. The destination is
  /// selected by the caller, so even a valid position has no effect here.
  static ArchivePreset decodePreset(List<int> bytes) {
    final blocks = _blocks(content(bytes)).take(2).toList();
    if (blocks.length != 1) {
      throw const FormatException('Expected a single GrandMeister preset');
    }
    final block = blocks.single;
    if (block.containsKey('number')) {
      _number(block, 'number', min: 1, max: 128);
    }
    return _preset(block);
  }

  static Iterable<Map<String, String>> _blocks(String source) sync* {
    Map<String, String>? current;
    final lines = LineSplitter.split(source);
    for (final (index, text) in lines.indexed) {
      final line = text.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      if (line == '[preset]') {
        if (current != null) yield current;
        current = {};
        continue;
      }
      final separator = line.indexOf('=');
      if (current == null || separator < 1) {
        throw FormatException(
          'Invalid GrandMeister record on line ${index + 1}',
        );
      }
      final field = line.substring(0, separator).trim();
      final key = field == 'treeble' ? 'treble' : field;
      if (!_controls.containsKey(key) &&
          !const {'number', 'name', 'author'}.contains(key)) {
        throw FormatException(
          'Unknown GrandMeister field on line ${index + 1}',
        );
      }
      if (current.containsKey(key)) {
        throw FormatException(
          'Repeated GrandMeister field on line ${index + 1}',
        );
      }
      current[key] = line.substring(separator + 1).trim();
    }
    if (current != null) yield current;
  }

  static int _number(
    Map<String, String> fields,
    String field, {
    int min = 0,
    int max = 255,
  }) {
    final value = int.tryParse(fields[field] ?? '', radix: 10);
    if (value == null || value < min || value > max) {
      throw FormatException('Missing or invalid GrandMeister $field');
    }
    return value;
  }

  static String _text(String value, String key, int limit) {
    if (value.isEmpty ||
        value.length > limit ||
        value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw FormatException(
        'Invalid GrandMeister $key (use 1–$limit characters on one line)',
      );
    }
    return value;
  }

  static ArchivePreset _preset(Map<String, String> fields) {
    final author = fields['author'];
    final raw = <int, int>{};
    for (final field in _controls.entries) {
      final value = _number(fields, field.key);
      // Interpret noncanonical selector positions as GM40Remote does
      // when packing its 32-byte record. Preserve all continuous values.
      raw[field.value] = switch (field.value) {
        31 => (value / 42).round().clamp(0, 3) * 42,
        30 => (value / 31).round().clamp(0, 4) * 31,
        55 || 63 || 64 => value == 0 ? 0 : 127,
        _ => value,
      };
    }
    return ArchivePreset.fromSysex(
      raw,
      name: _text(fields['name'] ?? '', 'name', 64),
      author: author == null ? null : _text(author, 'author', 1024),
    );
  }

  static Uint8List encode(List<ArchivePreset> presets) {
    final output = StringBuffer();
    for (final (slot, preset) in presets.indexed) {
      _write(output, preset, slot + 1);
    }
    return utf8.encode(output.toString());
  }

  static Uint8List encodePreset(ArchivePreset preset) {
    final output = StringBuffer();
    _write(output, preset, null);
    return utf8.encode(output.toString());
  }

  static void _write(StringBuffer output, ArchivePreset preset, int? number) {
    final title = preset.name?.trim() ?? '';
    final author = preset.author?.trim() ?? '';
    final fallback = number == null ? 'Untitled' : 'Preset $number';
    final name = _text(title.isEmpty ? fallback : title, 'name', 64);
    output.writeln('[preset]');
    if (number != null) output.writeln('number=$number');
    output.writeln('name=$name');
    final raw = preset.toSysex();
    for (final control in _controls.entries) {
      output.writeln('${control.key}=${raw[control.value]!}');
    }
    if (author.isNotEmpty) {
      output.writeln('author=${_text(author, 'author', 1024)}');
    }
  }
}
