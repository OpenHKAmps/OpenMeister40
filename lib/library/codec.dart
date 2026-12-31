/// GrandMeister 40 typed preset and memory. The model-specific adapters keep
/// live CC projections separate from the original archive precision.
library;

import '../amp/conversion.dart';
import '../amp/parameters.dart';
import 'archive.dart';

class Gm40Preset extends ArchivePreset {
  factory Gm40Preset({
    String? name,
    String? author,
    required Map<int, int> values,
  }) => Gm40Preset.fromSysex(
    ccToSysex({...defaultValues, ...values}),
    name: name,
    author: author,
  );

  factory Gm40Preset.fromSysex(
    Map<int, int> raw, {
    String? name,
    String? author,
  }) => Gm40Preset._(ArchivePreset.fromSysex(raw, name: name, author: author));

  Gm40Preset._(super.source) : super.fromSlot();
  late final Map<int, int> values = Map.unmodifiable(sysexToCc(toSysex()));

  /// Save an exact native edit without requantizing through seven-bit CC.
  /// Reuse existing archive fields and metadata wherever the tone is unchanged.
  Gm40Preset withRaw(Map<int, int> raw) => Gm40Preset._(updated(raw: raw));

  Gm40Preset copyWith({String? name, String? author, Map<int, int>? values}) =>
      Gm40Preset._(
        updated(
          name: name,
          author: author,
          raw: values == null
              ? null
              : ccToSysex({...this.values, ...values}, original: toSysex()),
        ),
      );
}

/// Ordered 128-slot library. Slot and active preset indexes are zero-based.
class Gm40Library extends ArchiveBank<Gm40Preset> {
  Gm40Library({
    required super.name,
    required super.presets,
    super.activePresetNumber,
    super.readOnly,
  }) : super(model: ArchiveModel.gm40);

  factory Gm40Library.decode(List<int> bytes) {
    final bank = ArchiveBank.decodeBank(bytes, ArchiveModel.gm40);
    return Gm40Library(
      name: bank.name,
      activePresetNumber: bank.activePresetNumber,
      readOnly: bank.readOnly,
      presets: bank.presets.map(Gm40Preset._).toList(),
    );
  }

  Gm40Library copyWith({
    String? name,
    List<Gm40Preset>? presets,
    int? activePresetNumber,
    bool? readOnly,
  }) => Gm40Library(
    name: name ?? this.name,
    presets: presets ?? this.presets,
    activePresetNumber: activePresetNumber ?? this.activePresetNumber,
    readOnly: readOnly ?? this.readOnly,
  );
}
