@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/live_controllers.dart';

import 'support/gm40_command_cases.dart' as manual;

void main() {
  test('Deluxe 40 ledger tracks every manual CC, editor binding and route policy', () {
    final lines = File('docs/commands.md').readAsLinesSync();
    const header =
        '| CC | Editor control | Binding | Wired policy | Physical evidence | Observation and limits |';
    expect(lines.where((line) => line == header), hasLength(1));
    final table = lines
        .skip(lines.indexOf(header) + 1)
        .takeWhile((line) => line.trim().isNotEmpty);
    expect(table.first, '| ---: | --- | --- | --- | --- | --- |');

    final bindings = <int, String>{};
    final live = <int>{};
    final toggles = <int>{};
    final confirmed = <int>{};
    final partial = <int>{};
    final untested = <int>{};
    for (final row in table.skip(1)) {
      final cells = row.split('|').map((cell) => cell.trim()).toList();
      expect(cells, hasLength(8), reason: row);
      expect([cells.first, cells.last], ['', ''], reason: row);
      final cc = int.parse(cells[1]);
      expect(bindings.containsKey(cc), isFalse, reason: 'Duplicate CC$cc');
      final parameter = byCc[cc];
      expect(parameter, isNotNull, reason: row);
      expect(cells[2], parameter!.label, reason: row);
      expect(cells[3], parameter.id, reason: row);
      bindings[cc] = cells[3];

      switch (cells[4]) {
        case 'Live':
          live.add(cc);
        case 'Toggle':
          toggles.add(cc);
        case 'Confirmed':
          confirmed.add(cc);
        default:
          fail('Unknown wired policy in $row');
      }
      switch (cells[5]) {
        case 'Partial':
          partial.add(cc);
        case 'Untested':
          untested.add(cc);
        default:
          fail('Unexpected evidence claim in $row');
      }
      expect(cells[6], isNotEmpty, reason: 'Missing observation for CC$cc');
    }

    expect(bindings, manual.chart);
    expect(bindings.keys, byCc.keys);
    expect(live, liveControllers);
    expect(live, hasLength(21));
    expect(toggles, {9});
    expect(confirmed, {7, 20, 30});
    final recall = lines.singleWhere(
      (line) => line.startsWith('| Program Change C0–CF |'),
    );
    expect(recall, startsWith('| Program Change C0–CF | Confirmed |'));
    // These are reviewed evidence limits, independent of transport policy.
    // Upgrade them only when new measurements are available.
    expect(untested, isEmpty);
    expect(partial, manual.chart.keys.toSet());
    expect(
      lines.join('\n'),
      contains('**${partial.length} of ${bindings.length} controllers**'),
    );
  });
}
