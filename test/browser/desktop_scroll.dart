@TestOn('browser')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/ui/amp_control.dart';
import 'package:web/web.dart' as web;

void main() {
  testWidgets('wheel over a dial never edits while the page can scroll', (
    tester,
  ) async {
    final edits = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: AmpControl(
            label: 'Gain',
            onAdjust: edits.add,
            child: const SizedBox.square(dimension: 80),
          ),
        ),
      ),
    );
    Future<void> wheel() async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(AmpControl)),
          scrollDelta: const Offset(0, 120),
        ),
      );
    }

    await wheel();
    expect(edits, [-1]);
    // The test runner fixes the body to the iframe. Simulate an overflowing
    // page outside that body without disturbing Flutter's own test surface.
    final root = web.document.documentElement!;
    final extent = web.HTMLDivElement();
    addTearDown(() => extent.remove());
    extent.style.cssText =
        'position:absolute; top:0; left:0; width:10000px; height:1px';
    root.appendChild(extent);
    expect(root.scrollWidth, greaterThan(root.clientWidth));
    await wheel();
    extent.style.cssText =
        'position:absolute; top:0; left:0; width:1px; height:10000px';
    expect(root.scrollHeight, greaterThan(root.clientHeight));
    await wheel();
    expect(edits, [-1]);
    extent.remove();
    await wheel();
    expect(edits, [-1, -1]);
  });
}
