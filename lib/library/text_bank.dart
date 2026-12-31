import 'dart:typed_data';

import 'archive.dart';
import 'codec.dart';
import 'text_records.dart';

/// Complete plain-text banks have 128 numbered records and no model marker.
/// The caller chooses the model from an explicit file type or workspace.
abstract final class TextBank {
  static Gm40Preset _preset(ArchivePreset record) => Gm40Preset.fromSysex(
    record.toSysex(),
    name: record.name,
    author: record.author,
  );

  static Gm40Library decode(List<int> bytes, {required String name}) =>
      Gm40Library(
        name: name,
        presets: TextRecords.decode(TextRecords.content(bytes))
            .map(_preset)
            .toList(),
      );

  static Uint8List encode(Gm40Library library) =>
      TextRecords.encode(library.presets);

  static Gm40Preset decodePreset(List<int> bytes) =>
      _preset(TextRecords.decodePreset(bytes));
  static Uint8List encodePreset(Gm40Preset preset) =>
      TextRecords.encodePreset(preset);
}
