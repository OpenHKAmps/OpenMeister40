/// Small, bounded subset of Apple's bplist00 for the GM40 archive.
///
/// Keyed archive UIDs are distinct from bplist object table indexes. No
/// Objective-C classes are instantiated, even on Apple platforms.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Explicit type marker keeps integer-valued floats floating on Dart web.
class PlistReal {
  const PlistReal(this.value, {this.wide = false});
  final double value;

  /// Preserve binary64 values from other Foundation encoders. New GM40
  /// numeric fields use binary32, as in every manufacturer file checked.
  final bool wide;
}

class Uid {
  const Uid(this.index);
  final int index;
}

const _invalid = FormatException('Invalid or unsupported binary property list');

// Dart strings may contain unpaired UTF-16 surrogates. Such strings cannot
// be represented reliably in other plist tools or in portable file names.
// Runes combines valid pairs and leaves only unmatched surrogates in range.
String _validatedText(String text) {
  if (text.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
    throw _invalid;
  }
  return text;
}

/// Read untrusted archives using explicit memory, work and depth limits.
/// The corpus contains fewer than 3000 bplist entries per complete bank.
class BinaryPlistReader {
  BinaryPlistReader._(this.data);
  final ByteData data;
  late int _refSize;
  late int _table;
  late List<int> _offsets;
  final _seen = <int, Object>{};
  int _remaining = 1000000;

  static Object decode(List<int> bytes) {
    if (bytes.length < 41 || bytes.length > 3 * 1024 * 1024) throw _invalid;
    // Reject invalid input before Uint8List silently truncates to eight bits.
    if (bytes is! Uint8List && bytes.any((value) => value < 0 || value > 255)) {
      throw _invalid;
    }
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    try {
      return BinaryPlistReader._(data)._read();
    } on RangeError {
      throw _invalid;
    }
  }

  // No 64-bit arithmetic required on JavaScript targets. Only the low
  // 32 bits of a trailer field can be nonzero at our file size limit.
  int _number(int start, int size) => switch (size) {
    1 => data.getUint8(start),
    2 => data.getUint16(start),
    4 => data.getUint32(start),
    8 when data.getUint32(start) == 0 => data.getUint32(start + 4),
    _ => throw _invalid,
  };

  Object _read() {
    if (_number(0, 4) != 0x62706c69 || _number(4, 4) != 0x73743030) {
      throw _invalid;
    }
    final trailer = data.lengthInBytes - 32;
    final width = data.getUint8(trailer + 6);
    _refSize = data.getUint8(trailer + 7);
    final count = _number(trailer + 8, 8);
    final root = _number(trailer + 16, 8);
    _table = _number(trailer + 24, 8);
    if (count < 1 ||
        count > 20000 ||
        !const {1, 2, 4, 8}.contains(width) ||
        !const {1, 2, 4, 8}.contains(_refSize) ||
        _table + width * count != trailer) {
      throw _invalid;
    }
    _offsets = List.generate(count, (i) => _number(_table + width * i, width));
    return _object(root, 0);
  }

  Object _object(int index, int depth) {
    if (depth > 12) throw _invalid;
    final cached = _seen[index];
    if (cached != null) return cached;
    var position = _offsets[index];
    if (position < 8 || position >= _table) throw _invalid;
    final tag = data.getUint8(position++);
    final kind = tag >> 4;
    final info = tag & 15;
    var count = info;
    if (kind != 8 && info == 15) {
      final size = data.getUint8(position++);
      if (size < 0x10 || size > 0x12) throw _invalid;
      final width = 1 << (size & 15);
      count = _number(position, width);
      position += width;
    }
    if (count > 4096 || (_remaining -= count + 1) < 0) throw _invalid;
    final size = switch (kind) {
      0 => 0,
      1 || 2 => 1 << info,
      5 => count,
      6 => 2 * count,
      8 => info + 1,
      10 => _refSize * count,
      13 => _refSize * count * 2,
      _ => throw _invalid,
    };
    if (position + size > _table) throw _invalid;
    Object reference(int i) =>
        _object(_number(position + i * _refSize, _refSize), depth + 1);
    final Object value;
    switch (kind) {
      case 0:
        if (tag != 8 && tag != 9) throw _invalid;
        value = tag == 9;
      case 1:
        value = _number(position, size);
      case 2:
        value = switch (size) {
          4 => PlistReal(data.getFloat32(position)),
          8 => PlistReal(data.getFloat64(position), wide: true),
          _ => throw _invalid,
        };
      case 5:
        value = ascii.decode(data.buffer.asUint8List(position, count));
      case 6:
        value = _validatedText(
          String.fromCharCodes(
            List.generate(count, (i) => data.getUint16(position + i * 2)),
          ),
        );
      case 8:
        value = Uid(_number(position, size));
      case 10:
        value = List<Object>.generate(count, reference);
      case 13:
        final map = <String, Object>{};
        for (var i = 0; i < count; i++) {
          final key = reference(i);
          if (key is! String || key.length > 128 || map.containsKey(key)) {
            throw _invalid;
          }
          map[key] = reference(count + i);
        }
        value = map;
      default:
        throw _invalid;
    }
    return _seen[index] = value;
  }
}

/// Writes the GM40 schema with 16-bit object references and 32-bit offsets.
/// Keys and strings are shared by value. Arrays contain references to
/// children, so identical strings never alias mutable object records.
class BinaryPlistWriter {
  BinaryPlistWriter._();
  final _nodes = <Object>[];
  final _strings = <String, int>{};
  final _output = BytesBuilder();

  static Uint8List encode(Map<String, Object> root) {
    final writer = BinaryPlistWriter._();
    writer._register(root);
    return writer._write();
  }

  int _register(Object value) {
    if (value is String) {
      final index = _strings[value];
      if (index != null) return index;
      _strings[value] = _nodes.length;
    }
    final id = _nodes.length;
    _nodes.add(value);
    if (value is Map<String, Object>) {
      _nodes[id] = (
        true,
        [...value.keys.map(_register), ...value.values.map(_register)],
      );
    } else if (value is List<Object>) {
      _nodes[id] = (false, value.map(_register).toList());
    }
    return id;
  }

  void _uint(int value, int size) {
    for (var i = size - 1; i >= 0; i--) {
      _output.addByte((value >> (8 * i)) & 255);
    }
  }

  void _length(int tag, int count) {
    if (count < 15) {
      _output.addByte(tag + count);
    } else {
      _output.add([tag + 15, 0x11]);
      _uint(count, 2);
    }
  }

  Uint8List _write() {
    _output.add('bplist00'.codeUnits);
    final offsets = <int>[];
    for (final node in _nodes) {
      offsets.add(_output.length);
      switch (node) {
        case bool b:
          _output.addByte(b ? 9 : 8);
        case int i:
          _output.addByte(0x12);
          _uint(i, 4);
        case Uid uid:
          _output.addByte(0x81);
          _uint(uid.index, 2);
        case PlistReal(value: final d, wide: final wide):
          _output.addByte(wide ? 0x23 : 0x22);
          final data = wide
              ? (ByteData(8)..setFloat64(0, d))
              : (ByteData(4)..setFloat32(0, d));
          _output.add(data.buffer.asUint8List());
        case String s:
          if (s.codeUnits.every((c) => c < 128)) {
            _length(0x50, s.length);
            _output.add(s.codeUnits);
          } else {
            _validatedText(s);
            _length(0x60, s.length);
            for (final unit in s.codeUnits) {
              _uint(unit, 2);
            }
          }
        case (bool isMap, List<int> refs):
          _length(isMap ? 0xd0 : 0xa0, isMap ? refs.length ~/ 2 : refs.length);
          for (final ref in refs) {
            _uint(ref, 2);
          }
        default:
          throw ArgumentError('Unsupported archive value');
      }
    }
    final table = _output.length;
    for (final offset in offsets) {
      _uint(offset, 4);
    }
    _output.add([0, 0, 0, 0, 0, 0, 4, 2]);
    for (final value in [offsets.length, 0, table]) {
      _uint(0, 4);
      _uint(value, 4);
    }
    return _output.takeBytes();
  }
}
