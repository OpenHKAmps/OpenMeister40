/// Shared GrandMeister keyed archive schema and lossless value conversion.
///
/// See docs/libraries.md for the evidence and limits of each conversion.
library;

import 'dart:typed_data';

import '../amp/parameters.dart' show delayCodeForMs, delayMsForCode;
import 'binary_plist.dart';

const _invalid = FormatException(
  'Malformed or unsupported GrandMeister library',
);
const _levels = {
  56: 'gain',
  57: 'volume',
  21: 'bass',
  22: 'mid',
  23: 'treble',
  24: 'resonance',
  25: 'presence',
  29: 'reverbLevel',
  28: 'delayLevel',
  27: 'delayFeedback',
  1: 'modIntensity',
};
const _switches = {63: 'noiseGate', 64: 'boost', 55: 'fxLoop'};

typedef _Fields = Map<String, Object>;

/// Library-only strings and original archive precision travel with each slot.
/// Editing a single knob must not quantize all the others to MIDI CC precision.
class ArchivePreset {
  /// GM40Remote initializes a blank slot in percentage space. Reconstructing
  /// it from native step 127 would replace exact 50.0 with about 49.804.
  factory ArchivePreset.empty() {
    const fields = <String, Object>{
      'version': 1,
      'presetBank': 127,
      'gain': PlistReal(50),
      'volume': PlistReal(50),
      'bass': PlistReal(50),
      'mid': PlistReal(50),
      'treble': PlistReal(50),
      'presence': PlistReal(50),
      'resonance': PlistReal(50),
      'reverbLevel': PlistReal(0),
      'delayLevel': PlistReal(0),
      'delayFeedback': PlistReal(0),
      'delayTime': PlistReal(51),
      'modIntensity': PlistReal(0),
      'modType': 0,
      'modRate': PlistReal(0),
      'soundChannel': 0,
      'speakerOff': true,
      'speakerPower': 0,
      'fxLoop': false,
      'boost': false,
      'noiseGate': false,
    };
    _validate(fields);
    return ArchivePreset._(null, null, fields);
  }

  factory ArchivePreset.fromSysex(
    Map<int, int> raw, {
    String? name,
    String? author,
  }) {
    return ArchivePreset._(name, author, _fieldsFromRaw(raw));
  }

  ArchivePreset._(this.name, this.author, this._fields);

  final String? name;
  final String? author;
  final _Fields _fields;
  late final Map<int, int> _raw = Map.unmodifiable(_rawFromFields(_fields));

  static final _emptyFields = ArchivePreset.empty()._fields;

  /// A replacement may skip confirmation only for an unlabelled, exact
  /// default slot. Native bytes alone can hide fractional archive edits.
  bool get isEmptyPreset {
    if (name?.isNotEmpty == true || author?.isNotEmpty == true) return false;
    for (final entry in _emptyFields.entries) {
      final value = _fields[entry.key];
      if (entry.value case PlistReal(value: final expected)) {
        if (_number(value) != expected) return false;
      } else if (value != entry.value) {
        return false;
      }
    }
    return true;
  }

  /// Preserve exact archive fields when constructing a model-typed slot.
  ArchivePreset.fromSlot(ArchivePreset source)
    : this._(source.name, source.author, source._fields);

  // Keep numeric values in their original archive type until the user
  // edits that knob. Also accept integral percentages for compatibility.
  static num _number(Object? field) => switch (field) {
    PlistReal(:final value) => value,
    int value => value,
    _ => throw _invalid,
  };

  /// Keep the archive's milliseconds until the user edits this control.
  int get delayMs => _number(_fields['delayTime']).round();

  Map<int, int> toSysex() => _raw;

  ArchivePreset updated({String? name, String? author, Map<int, int>? raw}) {
    final fields = raw == null ? _fields : _fieldsFromRaw(raw, previous: this);
    return ArchivePreset._(name ?? this.name, author ?? this.author, fields);
  }

  /// Reuse archive fields when edits did not change the corresponding raw
  /// value. For instance 50.0 percent is not an integral number of 255ths.
  static _Fields _fieldsFromRaw(Map<int, int> raw, {ArchivePreset? previous}) {
    for (final entry in {31: 42, 30: 31, 63: 127, 64: 127, 55: 127}.entries) {
      final value = raw[entry.key];
      if (value == null ||
          value < 0 ||
          value > 127 ||
          value % entry.value != 0) {
        throw _invalid;
      }
    }
    for (final id in [..._levels.keys, 4, 12]) {
      final value = raw[id];
      if (value == null || value < 0 || value > 255) throw _invalid;
    }
    final old = previous?._raw;
    final fields = <String, Object>{
      'version': 1,
      'presetBank': previous?._fields['presetBank'] ?? 127,
      for (final entry in _levels.entries)
        entry.value: PlistReal(raw[entry.key]! * 100 / 255),
      for (final entry in _switches.entries) entry.value: raw[entry.key]! >= 64,
      'delayTime': PlistReal(delayMsForCode(raw[4]!)),
      'modType': raw[12]! ~/ 64,
      'modRate': PlistReal((raw[12]! % 64) * 100 / 63),
      'soundChannel': raw[31]! ~/ 42,
      'speakerOff': raw[30] == 0,
      'speakerPower': raw[30] == 0 ? 0 : raw[30]! ~/ 31 - 1,
    };
    if (previous != null && old != null) {
      for (final entry in {..._levels, 4: 'delayTime'}.entries) {
        if (old[entry.key] == raw[entry.key]) {
          fields[entry.value] = previous._fields[entry.value]!;
        }
      }
      if (old[12]! % 64 == raw[12]! % 64) {
        fields['modRate'] = previous._fields['modRate']!;
      }
      if (old[30] == raw[30]) {
        fields['speakerPower'] = previous._fields['speakerPower']!;
      }
    }
    _validate(fields);
    return fields;
  }

  static void _validate(_Fields fields) {
    int integer(String key, int max) {
      final v = fields[key];
      if (v is! int || v < 0 || v > max) throw _invalid;
      return v;
    }

    void continuous(String key, int min, int max) {
      final value = _number(fields[key]);
      if (!value.isFinite || value < min || value > max) throw _invalid;
    }

    if (integer('version', 1) != 1) throw _invalid;
    integer('presetBank', 127);
    for (final key in ['modType', 'soundChannel', 'speakerPower']) {
      integer(key, 3);
    }
    for (final key in [..._switches.values, 'speakerOff']) {
      if (fields[key] is! bool) throw _invalid;
    }
    for (final key in [..._levels.values, 'modRate']) {
      continuous(key, 0, 100);
    }
    continuous('delayTime', 51, 1360);
    // Unknown extension keys could hold UIDs. Reject rather than re-emit
    // dangling references into a different object table.
    if (fields.length != 22) throw _invalid;
  }

  static Map<int, int> _rawFromFields(_Fields fields) {
    // GM40Remote 1.1.1 (25022702) first uses a binary32 percentage, then
    // scales in double precision. The literal 2.55 matters at 50 and 90.
    // Narrow only this projection, retaining the original archived numbers.
    final percent = Float32List(1);
    int level(String key) {
      percent[0] = _number(fields[key]).toDouble();
      return (percent[0] * 2.55 + 0.5).truncate();
    }

    return {
      for (final entry in _levels.entries) entry.key: level(entry.value),
      for (final entry in _switches.entries)
        entry.key: fields[entry.value] == true ? 127 : 0,
      4: delayCodeForMs(_number(fields['delayTime'])),
      12:
          (fields['modType'] as int) * 64 +
          (_number(fields['modRate']) * 63 / 100).round(),
      31: (fields['soundChannel'] as int) * 42,
      30: fields['speakerOff'] == true
          ? 0
          : ((fields['speakerPower'] as int) + 1) * 31,
    };
  }
}

/// Tags are selected by the caller's model. Never infer a GM36 from a GM40
/// file extension or accept a mixed array of GM36Preset and GM40Preset.
enum ArchiveModel {
  gm36('GM36Memory', 'GM36Preset', 'readonly'),
  gm40('GM40Memory', 'GM40Preset', 'readonly');

  const ArchiveModel(this.memoryClass, this.presetClass, this.protectionKey);
  final String memoryClass;
  final String presetClass;
  final String protectionKey;
}

/// Ordered 128-slot library. Slot and active preset indexes are zero-based.
class ArchiveBank<P extends ArchivePreset> {
  ArchiveBank({
    required this.model,
    required this.name,
    required List<P> presets,
    this.activePresetNumber = 0,
    this.readOnly = false,
  }) : presets = List.unmodifiable(presets) {
    if (presets.length != 128 ||
        activePresetNumber < 0 ||
        activePresetNumber >= 128) {
      throw _invalid;
    }
  }

  final ArchiveModel model;
  final String name;
  final List<P> presets;
  final int activePresetNumber;
  final bool readOnly;

  static ArchiveBank<ArchivePreset> decodeBank(
    List<int> bytes,
    ArchiveModel model,
  ) {
    try {
      final archive = BinaryPlistReader.decode(bytes) as _Fields;
      if (archive.length != 4 ||
          archive[r'$archiver'] != 'NSKeyedArchiver' ||
          archive[r'$version'] != 100000) {
        throw _invalid;
      }
      final objects = archive[r'$objects'] as List<Object>;
      if (objects.firstOrNull != r'$null') throw _invalid;
      Object resolve(Object? ref) => objects[(ref as Uid).index];
      String? text(Object? ref) {
        if ((ref as Uid).index == 0) return null;
        final value = resolve(ref) as String;
        if (value.length > 1024) throw _invalid;
        return value;
      }

      _Fields record(Object? ref, String expected) {
        final map = resolve(ref) as _Fields;
        final type = resolve(map[r'$class']) as _Fields;
        final name = type[r'$classname'];
        final immutableArray =
            expected == 'NSMutableArray' && name == 'NSArray';
        if (type.length != 2 || (name != expected && !immutableArray)) {
          throw _invalid;
        }
        final classes = type[r'$classes'] as List<Object>;
        final hierarchy = [
          name,
          if (name == 'NSMutableArray') 'NSArray',
          'NSObject',
        ];
        if (classes.length != hierarchy.length) throw _invalid;
        for (final (index, value) in classes.indexed) {
          if (value != hierarchy[index]) throw _invalid;
        }
        return map;
      }

      final top = archive[r'$top'] as _Fields;
      if (top.length != 1) throw _invalid;
      final root = record(top['root'], model.memoryClass);
      if (root['version'] != 1 || root.length != 6) throw _invalid;
      // GM36Remote uses "readonly". Earlier community archives used
      // "readOnly". The alias applies only to explicitly selected GM36 data.
      final legacy = model == ArchiveModel.gm36 && root.containsKey('readOnly');
      if (legacy && root.containsKey(model.protectionKey)) throw _invalid;
      final array = record(root['presets'], 'NSMutableArray');
      final entries = array['NS.objects'] as List<Object>;
      if (array.length != 2 || entries.length != 128) throw _invalid;
      final presets = <ArchivePreset>[];
      for (final entry in entries) {
        final fields = {...record(entry, model.presetClass)};
        if (fields.remove('presetNumber') != presets.length) throw _invalid;
        fields.remove(r'$class');
        final name = text(fields.remove('name'));
        final author = text(fields.remove('author'));
        ArchivePreset._validate(fields);
        presets.add(ArchivePreset._(name, author, fields));
      }
      return ArchiveBank<ArchivePreset>(
        model: model,
        name: text(root['name']) ?? (throw _invalid),
        presets: presets,
        activePresetNumber: root['activePresetNumber'] as int,
        readOnly: root[legacy ? 'readOnly' : model.protectionKey] as bool,
      );
    } on TypeError {
      throw _invalid;
    } on RangeError {
      throw _invalid;
    }
  }

  Uint8List encode() {
    final objects = <Object>[r'$null'];
    Uid add(Object value) {
      objects.add(value);
      return Uid(objects.length - 1);
    }

    Uid text(String? value) {
      if (value == null) return const Uid(0);
      if (value.length > 1024) {
        throw const FormatException('Library text exceeds 1024 UTF-16 units');
      }
      return add(value);
    }

    Uid descriptor(String type, {String? parent}) => add(<String, Object>{
      r'$classname': type,
      r'$classes': [type, ?parent, 'NSObject'],
    });

    final root = <String, Object>{};
    final rootRef = add(root);
    final slots = <Uid>[];
    root.addAll({
      'name': text(name),
      'presets': add(<String, Object>{
        r'$class': descriptor('NSMutableArray', parent: 'NSArray'),
        'NS.objects': slots,
      }),
      model.protectionKey: readOnly,
      'version': 1,
      'activePresetNumber': activePresetNumber,
      r'$class': descriptor(model.memoryClass),
    });
    final type = descriptor(model.presetClass);
    for (final preset in presets) {
      slots.add(
        add(<String, Object>{
          ...preset._fields,
          'presetNumber': slots.length,
          'name': text(preset.name),
          'author': text(preset.author),
          r'$class': type,
        }),
      );
    }
    return BinaryPlistWriter.encode({
      r'$archiver': 'NSKeyedArchiver',
      r'$version': 100000,
      r'$objects': objects,
      r'$top': <String, Object>{'root': rootRef},
    });
  }
}
