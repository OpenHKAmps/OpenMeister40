import '../amp/parameters.dart';
import '../protocol/sysex.dart';
import 'codec.dart';

typedef FieldChange = ({String field, String before, String after});
typedef SlotChange = ({int slot, String title, List<FieldChange> fields});

/// Show the exact step alongside the percent in both comparison views.
String formatNativeLevel(int value) =>
    '${(value * 100 / 255).round()}% ($value/255)';

/// Compare the projected amp fields, preserving the low bit of continuous
/// controls. Metadata is compared only when both sides are app libraries.
/// Reserved bytes are comparable only when both exact frames are available.
class BankComparison {
  BankComparison._(this.before, this.after, this.changes);
  final String before;
  final String after;
  final List<SlotChange> changes;

  factory BankComparison.frames(
    List<int> before,
    List<int> after, {
    required String target,
  }) => BankComparison._compare(
    'AMP',
    target,
    GmSysex.decode(before).bank,
    GmSysex.decode(after).bank,
    exact: true,
  );

  factory BankComparison.libraries(
    Gm40Library a,
    Gm40Library b, {
    List<int>? firstDump,
    List<int>? secondDump,
  }) {
    List<GmPreset> project(Gm40Library library, List<int>? bytes) =>
        bytes != null
        ? GmSysex.decode(bytes).bank
        : [for (final p in library.presets) GmPreset.fromValues(p.toSysex())];
    return BankComparison._compare(
      a.name,
      b.name,
      project(a, firstDump),
      project(b, secondDump),
      first: a,
      second: b,
      exact: firstDump != null && secondDump != null,
    );
  }

  factory BankComparison._compare(
    String before,
    String after,
    List<GmPreset> a,
    List<GmPreset> b, {
    Gm40Library? first,
    Gm40Library? second,
    required bool exact,
  }) {
    final changes = <SlotChange>[];
    for (var i = 0; i < 128; i++) {
      final fields = <FieldChange>[];
      void add(String key, String? left, String? right) {
        if (left != right) {
          fields.add((field: key, before: left ?? '—', after: right ?? '—'));
        }
      }

      final x = first?.presets[i];
      final y = second?.presets[i];
      add('Name', x?.name, y?.name);
      add('Author', x?.author, y?.author);
      for (final id in a[i].values.keys) {
        final left = a[i].values[id]!;
        final right = b[i].values[id]!;
        if (id == 12) {
          final choices = byCc[id]!.choices;
          add('Modulation type', choices[left >> 6], choices[right >> 6]);
          add('Modulation rate', '${left & 63}/63', '${right & 63}/63');
        } else if (left != right) {
          final param = byCc[id]!;
          String format(int value) {
            if (param.choices.isNotEmpty) return param.display(value);
            if (id == 4) return '${delayMsForCode(value).round()} ms';
            return formatNativeLevel(value);
          }

          add(param.label, format(left), format(right));
        }
      }
      if (exact) {
        // Re-encode using the same known fields. Any remaining difference
        // belongs to opaque storage, even when the audible controls match.
        final normalized = GmPreset.fromValues(b[i].values, base: a[i]);
        for (var j = 0; j < 32; j++) {
          if (normalized.bytes[j] != b[i].bytes[j]) {
            final mask = j == 30 ? 0x7e : 0x7f;
            add(
              'Reserved bits at byte $j',
              '${a[i].bytes[j] & mask}',
              '${b[i].bytes[j] & mask}',
            );
          }
        }
      }
      if (fields.isNotEmpty) {
        changes.add((
          slot: i,
          title: y?.name ?? x?.name ?? '',
          fields: List.unmodifiable(fields),
        ));
      }
    }
    return BankComparison._(before, after, List.unmodifiable(changes));
  }
}
