import '../amp/parameters.dart';
import '../protocol/sysex.dart';
import 'codec.dart';

/// Only continuous level fields have a pair of native 0–255 meter values.
/// Labels and credits are arbitrary text and must never drive a meter.
typedef FieldChange = ({
  String field,
  String before,
  String after,
  ({int before, int after})? levels,
});

/// Search both sets of credits even when only a control changed. Keep the
/// normalized text with the report so filtering never rebuilds the fields.
class SlotChange {
  SlotChange._(this.slot, this.title, this.fields, Iterable<String?> credits)
    : _search = [
        ...credits.whereType<String>(),
        for (final field in fields)
          '${field.field} ${field.before} ${field.after}',
      ].join(' ').toLowerCase();

  final int slot;
  final String title;
  final List<FieldChange> fields;
  final String _search;

  String get address => '${1 + slot ~/ 4}${"ABCD"[slot % 4]}';

  /// A leading # limits numeric searches to the one-based preset number.
  bool matches(String query) {
    final term = query.trim().toLowerCase();
    if (term.startsWith('#')) {
      return int.tryParse(term.substring(1)) == slot + 1;
    }
    return term == '${slot + 1}' ||
        term == address.toLowerCase() ||
        _search.contains(term);
  }
}

/// Show the exact step alongside the percent in both comparison views.
String formatNativeLevel(int value) =>
    '${(value * 100 / 255).round()}% ($value/255)';

/// Compare the projected amp fields, preserving the low bit of continuous
/// controls. Metadata is compared only when both sides are app libraries.
/// Reserved bytes are comparable only when both exact frames are available.
class BankComparison {
  BankComparison._(
    this.before,
    this.after,
    this.includeCredits,
    this.includeReserved,
    this.changes,
  );
  final String before;
  final String after;
  final bool includeCredits;
  final bool includeReserved;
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
      void add(
        String label,
        String? before,
        String? after, {
        ({int before, int after})? levels,
      }) {
        if (before != after) {
          fields.add((
            field: label,
            before: before ?? '—',
            after: after ?? '—',
            levels: levels,
          ));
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

          add(
            param.label,
            format(left),
            format(right),
            levels: nativeLevelFields.contains(id)
                ? (before: left, after: right)
                : null,
          );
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
        changes.add(
          SlotChange._(i, y?.name ?? x?.name ?? '', List.unmodifiable(fields), [
            x?.name,
            x?.author,
            y?.name,
            y?.author,
          ]),
        );
      }
    }
    return BankComparison._(
      before,
      after,
      first != null && second != null,
      exact,
      List.unmodifiable(changes),
    );
  }
}
