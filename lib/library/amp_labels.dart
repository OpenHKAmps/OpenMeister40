import '../protocol/sysex.dart';
import 'codec.dart';

typedef AmpLabel = ({String name, String credit});
typedef _Title = ({String name, String author});

/// GM40 records contain no names. These are display hints for stored sounds,
/// never preset identities, evidence of a recall, or metadata for an export.
final class AmpLabels {
  AmpLabels({
    required this._active,
    required Iterable<Gm40Library> references,
    Gm40Library? factoryReference,
  }) {
    for (final reference in references) {
      for (final preset in reference.presets) {
        _index(_references, preset);
      }
    }
    // Only the first 90 rows of the pinned community bank matched the
    // reference tables. GM40Remote excludes Volume when comparing these.
    if (factoryReference != null) {
      for (final preset in factoryReference.presets.take(90)) {
        _index(_factory, preset, ignoreVolume: true);
      }
    }
  }

  final Gm40Library _active;
  final _references = <String, _Title?>{};
  final _factory = <String, _Title?>{};

  /// Pack the known fields in wire order. This excludes reserved bits and
  /// keeps the low bit of every dial. Never match a seven-bit projection.
  static String _key(Map<int, int> raw, {bool ignoreVolume = false}) =>
      String.fromCharCodes(
        GmPreset.fromValues(ignoreVolume ? {...raw, 57: 0} : raw).bytes,
      );

  static _Title? _title(Gm40Preset preset) {
    final name = preset.name?.trim();
    if (name == null || name.isEmpty) return null;
    return (name: name, author: preset.author?.trim() ?? '');
  }

  static void _index(
    Map<String, _Title?> index,
    Gm40Preset preset, {
    bool ignoreVolume = false,
  }) {
    final title = _title(preset);
    if (title == null) return;
    final key = _key(preset.toSysex(), ignoreVolume: ignoreVolume);
    // Conflicting labels remain ambiguous regardless of catalogue order.
    index.update(
      key,
      (old) => old == title ? old : null,
      ifAbsent: () => title,
    );
  }

  AmpLabel forSlot(int slot, Map<int, int>? stored) {
    final position = '${slot ~/ 4 + 1}${'ABCD'[slot % 4]}';
    final fallback = (name: 'AMP $position', credit: '');
    if (stored == null) return fallback;
    AmpLabel credit(_Title title, String source) => (
      name: title.name,
      credit: title.author.isEmpty ? source : '$source • ${title.author}',
    );
    final key = _key(stored);
    final local = _active.presets[slot];
    final title = _title(local);
    if (title != null && key == _key(local.toSysex())) {
      return credit(title, 'APP match');
    }
    if (_references.containsKey(key)) {
      final match = _references[key];
      return match == null ? fallback : credit(match, 'Reference match');
    }
    if (_factory.isNotEmpty) {
      final match = _factory[_key(stored, ignoreVolume: true)];
      if (match != null) return credit(match, 'Factory • volume differs');
    }
    return fallback;
  }
}
