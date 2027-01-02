import '../amp/parameters.dart';
import '../protocol/sysex.dart';
import 'codec.dart';

part 'comparison_fields.dart';

/// Search both sets of credits even when only a control changed. Keep the
/// normalized text with the report so filtering never rebuilds the fields.
class SlotChange {
  SlotChange._(this.slot, this.title, this.fields, this._credits)
    : _search = [
        _credits,
        for (final field in fields)
          '${field.field} ${field.before} ${field.after}',
      ].join(' ').toLowerCase();

  final int slot;
  final String title;
  final List<FieldChange> fields;
  final String _credits;
  final String _search;

  /// Intersect filters on the same field. Search remains scoped to visible
  /// differences and the slot's original names and authors.
  SlotChange? filtered(ChangeDirection direction, ControlGroup group) {
    if (direction == ChangeDirection.all && group == ControlGroup.all) {
      return this;
    }
    final visible = fields
        .where(
          (field) =>
              (direction == ChangeDirection.all ||
                  field.direction == direction) &&
              (group == ControlGroup.all || field.group == group),
        )
        .toList();
    if (visible.isEmpty) return null;
    if (visible.length == fields.length) return this;
    return SlotChange._(slot, title, List.unmodifiable(visible), _credits);
  }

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
      void add(String label, String? before, String? after) {
        if (before != after) {
          fields.add(FieldChange._(label, before ?? '—', after ?? '—'));
        }
      }

      final x = first?.presets[i];
      final y = second?.presets[i];
      add('Name', x?.name, y?.name);
      add('Author', x?.author, y?.author);
      for (final entry in a[i].values.entries) {
        final rightValue = b[i].values[entry.key]!;
        if (entry.value != rightValue) {
          fields.addAll(_controlChanges(entry.key, entry.value, rightValue));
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
          SlotChange._(
            i,
            y?.name ?? x?.name ?? '',
            List.unmodifiable(fields),
            [
              x?.name,
              x?.author,
              y?.name,
              y?.author,
            ].whereType<String>().join(' '),
          ),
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
