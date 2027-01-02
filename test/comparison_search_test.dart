import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/library/codec.dart';
import 'package:openmeister40/library/comparison.dart';
import 'package:openmeister40/protocol/sysex.dart';

void main() {
  final base = GmPreset.fromBytes(List.filled(32, 0));
  final bank = Gm40Library(
    name: 'Set',
    presets: [
      for (var i = 0; i < 128; i++)
        Gm40Preset.fromSysex(
          {...base.values, 56: i * 2, 30: 93},
          name: i == 127 ? 'Encore' : null,
          author: i == 127 ? 'Álvaro' : null,
        ),
    ],
  );

  test('all 128 addresses, exact slot queries and unchanged credits are searchable', () {
    final edited = bank.copyWith(
      presets: [
        for (final (i, preset) in bank.presets.indexed)
          preset.withRaw({
            ...preset.toSysex(),
            56: i * 2 + 1,
            if (i == 127) ...{30: 124, 12: 67, 4: 255},
          }),
      ],
    );
    final report = BankComparison.libraries(bank, edited);
    expect(report.includeCredits, isTrue);
    expect(report.includeReserved, isFalse);
    expect(report.changes, hasLength(128));
    for (final row in report.changes) {
      expect(row.matches('#${row.slot + 1}'), isTrue);
      expect(row.matches('#${row.slot + 2}'), isFalse);
    }
    expect(report.changes.first.address, '1A');
    final last = report.changes.last;
    expect(last.address, '32D');
    expect(last.fields.map((f) => f.field), isNot(contains('Author')));
    for (final query in [
      '',
      ' #128 ',
      '128',
      '32d',
      'ENCORE',
      'álvaro',
      'gain',
      '254/255',
      '255/255',
      'Power Soak',
      '20 W',
      '40 W',
      'Flanger',
      '1360 ms',
    ]) {
      expect(last.matches(query), isTrue, reason: query);
    }
    for (final query in ['#', '#129', '#255', '32c', '36 W']) {
      expect(last.matches(query), isFalse, reason: query);
    }
    expect(() => report.changes.clear(), throwsUnsupportedError);
    expect(() => last.fields.clear(), throwsUnsupportedError);
  });

  test('both sides of a credit change remain searchable', () {
    final renamed = bank.copyWith(
      presets: [
        ...bank.presets.take(127),
        bank.presets.last.copyWith(name: 'Finale', author: 'Morgan'),
      ],
    );
    final row = BankComparison.libraries(bank, renamed).changes.single;
    expect(row.title, 'Finale');
    for (final query in ['Encore', 'Finale', 'Álvaro', 'Morgan']) {
      expect(row.matches(query), isTrue);
    }
  });

  test(
    'report scope reflects the available sources even with no visible changes',
    () {
      final records = [
        for (final preset in bank.presets)
          GmPreset.fromValues(preset.toSysex()),
      ];
      final before = GmSysex.reportBank(records);
      records.last = GmPreset.fromBytes(records.last.bytes.toList()..[30] = 64);
      final after = GmSysex.reportBank(records);
      final partial = BankComparison.libraries(bank, bank, firstDump: after);
      expect(partial.includeCredits, isTrue);
      expect(partial.includeReserved, isFalse);
      expect(partial.changes, isEmpty);
      final paired = BankComparison.libraries(
        bank,
        bank,
        firstDump: before,
        secondDump: after,
      );
      expect(paired.includeCredits, isTrue);
      expect(paired.includeReserved, isTrue);
      expect(paired.changes.single.matches('Álvaro'), isTrue);
      final raw = BankComparison.frames(before, after, target: 'Backup');
      expect(raw.includeCredits, isFalse);
      expect(raw.includeReserved, isTrue);
      expect(raw.changes.single.matches('Álvaro'), isFalse);
      expect(raw.changes.single.matches('reserved bits at byte 30'), isTrue);
      expect(raw.changes.single.fields.single.after, '64');
    },
  );
}
