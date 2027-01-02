import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/ui/guide.dart';

Future<void> _search(WidgetTester tester, String value) async {
  final field = find.descendant(
    of: find.byType(SearchBar),
    matching: find.byType(EditableText),
  );
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

String _body(WidgetTester tester) =>
    tester.widget<SelectableText>(find.byType(SelectableText)).data!;

void main() {
  testWidgets('Search finds manual text and CC labels, clears empty results', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
    await _search(tester, 'pedals FSM-432');
    expect(
      find.text('FSM-432 footswitch and expression pedals'),
      findsOneWidget,
    );
    await _search(tester, 'cc 31');
    expect(find.text('CC 31 · Channel'), findsOneWidget);
    await _search(tester, 'nonesuch');
    expect(find.text('No matching topics'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('GrandMeister Deluxe 40'), findsOneWidget);
  });

  testWidgets('numeric search returns exactly one complete controller row', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
    for (final parameter in parameters) {
      await _search(tester, '${parameter.cc}');
      expect(
        find.text('CC ${parameter.cc} · ${parameter.label}'),
        findsOneWidget,
      );
      final body = _body(tester);
      if (parameter.choices.isEmpty) {
        expect(body, contains('0 to 127'));
        continue;
      }
      final ranges = RegExp(
        r'^(\d+)–(\d+)  (.+)$',
        multiLine: true,
      ).allMatches(body);
      final labels = <String>[];
      for (final range in ranges) {
        final low = int.parse(range[1]!);
        final high = int.parse(range[2]!);
        expect(low, labels.length, reason: 'CC ${parameter.cc} has no gaps');
        labels.addAll(List.filled(high - low + 1, range[3]!));
      }
      expect(labels, List.generate(128, parameter.display));
    }
  });

  testWidgets('CC aliases, leading zeros and additional words stay exact', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
    for (final query in ['CC1', 'cc #001', '  #1  ', '1', 'CC 1 mod']) {
      await _search(tester, query);
      expect(find.text('CC 1 · Mod intensity'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
    }
    await _search(tester, 'ultra cc031');
    expect(_body(tester), contains('96–127  Ultra'));
    for (final query in ['CC 3', 'CC 31 tremolo', 'cc#128']) {
      await _search(tester, query);
      expect(find.text('No matching topics'), findsOneWidget);
    }
    await _search(tester, 'bank 32');
    expect(find.text('Bank and preset numbers'), findsOneWidget);
  });

  testWidgets('ranges distinguish physical controls and reported exceptions', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
    await _search(tester, 'cc30');
    expect(_body(tester), contains('78–101  20 W\n102–127  40 W'));
    expect(_body(tester), contains('physical output'));
    expect(_body(tester), contains('applies it immediately'));
    await _search(tester, 'CC12');
    expect(_body(tester), contains('32–63  Flanger'));
    expect(_body(tester), contains('CC 26'));
    await _search(tester, 'CC 64');
    expect(_body(tester), contains('64–127  On'));
    expect(_body(tester), contains('both ranges'));
    await _search(tester, 'cc4');
    expect(_body(tester), contains('51–1360 ms'));
    await _search(tester, 'cc36');
    expect(_body(tester), contains('Six pairs sent from a computer'));
    expect(
      _body(tester),
      contains('haven’t tested taps on a physical FSM-432'),
    );
    await _search(tester, 'cc16');
    expect(_body(tester), contains('slots 1–128'));
    await _search(tester, 'cc80');
    expect(_body(tester), contains('threshold is inferred'));
  });

  testWidgets('workflows are searchable from menu labels and recovery terms', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
    await _search(tester, 'try the simulator');
    // Workflow searches can also find related topics, such as Store.
    expect(find.text('Connect MIDI or try the simulator'), findsOneWidget);
    expect(
      find.textContaining('Global Settings → Midi channel → MIDI connection'),
      findsOneWidget,
    );
    expect(find.textContaining('simsim and press Enter'), findsOneWidget);
    await _search(tester, 'find MIDI devices');
    expect(_body(tester), contains('Read current tone'));
    await _search(tester, 'listen after WPS');
    expect(_body(tester), contains('Connect WMI-1'));
    await _search(tester, 'preset catalogue');
    expect(_body(tester), contains('Duplicate'));
    await _search(tester, '.gm36memory');
    expect(_body(tester), contains('Library → Import'));
    expect(_body(tester), contains('18 W becomes 20 W and 36 W becomes 40 W'));
    expect(_body(tester), contains('Import copy to add the library or Cancel'));
    await _search(tester, 'Compare temporary reference');
    expect(_body(tester), contains('cannot confirm the sounding preset'));
    expect(_body(tester), contains('Store is disabled'));
    await _search(tester, 'Compare with active');
    expect(_body(tester), contains('Compare Memories'));
    expect(_body(tester), contains('#128'));
    expect(_body(tester), contains('requires two raw banks'));
    await _search(tester, 'Show exact values');
    final comparison = _body(tester);
    expect(comparison, contains('read-only'));
    expect(comparison, contains('native precision'));
    expect(comparison, contains('Show exact values is on by default'));
    expect(comparison, contains('Increased, Decreased and Other'));
    expect(comparison, contains('Expand all and Collapse all'));
    await _search(tester, 'Export SysEx');
    final exportTopics = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((topic) => topic.data!);
    expect(exportTopics, contains(contains('two matching full-bank reads')));
    expect(exportTopics, contains(contains('Extract it before importing')));
    await _search(tester, 'transfer history');
    expect(_body(tester), contains('no automatic rollback'));
    await _search(tester, 'physical program change');
    expect(_body(tester), contains('armed amp'));
    expect(_body(tester), contains('PRESET and A–D recall immediately'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Guide distinguishes wired verification, monitoring and blocked changes',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: AmpGuide()));
      for (final (search, fragment) in [
        (
          'identity is unconfirmed',
          'Split ports and recognized wireless routes are monitor only',
        ),
        ('live hardware checks', '25 of 25'),
        ('MIDI menu power failure', 'Live turns off'),
        (
          'read factory presets from amp',
          'without changing your stored presets',
        ),
        ('Modified flag', 'Use Compare'),
        ('reset', 'Reset APP defaults'),
        ('live hardware checks', 'discards unsent Monitor edits'),
        ('power soak and mute', 'changes only the local indicator'),
        ('store and copy presets', 'turns off Live edits'),
        ('store and copy presets', 'holding Store requires a known slot'),
        ('store and copy presets', 'Simulator saves directly'),
        ('store and copy presets', 'edit a knob to cancel'),
        ('firmware 1.16', 'All 128 presets were changed and restored'),
        ('audition APP slot', 'refreshes settings first'),
        ('edit amplifier settings defaults', 'tap Apply changes'),
        ('reserved data mismatch', 'blocks the entire transfer'),
        ('cc9', '16-byte settings report'),
        ('cc9', 'stays local in APP'),
        ('cc7', 'even at 127'),
        ('cc20', 'even at 127'),
        ('emulate expression', 'Physical pedals remain untested'),
        ('emulate expression', 'Tapping Send 64'),
        ('store and copy presets', 'tap Store to overwrite that slot'),
        ('audition APP slot', 'can change sound and volume immediately'),
        (
          'amplifier setup and output power',
          'selecting its default applies immediately',
        ),
      ]) {
        await _search(tester, search);
        expect(find.byType(SelectableText), findsOneWidget, reason: search);
        expect(_body(tester), contains(fragment), reason: search);
      }
      // Bank searches cover both the simulator and a physical transfer.
      await _search(tester, 'transfer or restore a bank');
      expect(find.textContaining('before tapping Restore'), findsOneWidget);
      expect(
        find.textContaining('each Power Soak change by slot'),
        findsOneWidget,
      );
      expect(
        find.textContaining('replaces the simulator bank immediately'),
        findsOneWidget,
      );
      final live = <int>[];
      for (final parameter in parameters) {
        await _search(tester, 'cc${parameter.cc}');
        if (_body(tester).contains('Available in Live edits')) {
          live.add(parameter.cc);
        }
      }
      expect(live.length, 21);
      expect(live, containsAll([31, 24, 25]));
      expect(live.toSet().intersection({7, 9, 20, 30}), isEmpty);
    },
  );

  testWidgets(
    'Reference stays scrollable on a narrow screen with larger text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 440));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: AmpGuide(),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
