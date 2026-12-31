// Render the production GM40 editor from a live, output-sealed workstation.
// No platform input or MIDI writes are enabled through this test surface.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/ui/amp_editor.dart';
import 'package:openmeister40/ui/remote.dart';
import 'package:material_ui/material_ui.dart';

class PassiveFaceplate {
  PassiveFaceplate(this.root);
  final Directory root;
  final _frame = GlobalKey();
  bool _mounted = false;

  Future<void> attach(Workstation studio) async {
    if (!studio.hardware ||
        studio.amp.live ||
        (!studio.amp.simulated && !studio.amp.panelCurrent)) {
      throw StateError('No read-only panel.');
    }
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          colorSchemeSeed: Colors.blue,
          scaffoldBackgroundColor: Colors.black,
        ),
        home: RepaintBoundary(
          key: _frame,
          child: ExcludeFocus(
            child: IgnorePointer(child: Remote(studio: studio)),
          ),
        ),
      ),
    );
    _mounted = true;
    await capture(studio, 'connected');
  }

  Future<void> capture(Workstation studio, String name) async {
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 5),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 5),
    );
    final rootElement = _frame.currentContext!;
    if (!rootElement.mounted) throw StateError("No editor surface.");
    AmpEditor? editor;
    void visit(Element element) {
      if (element.widget case final AmpEditor amp) editor = amp;
      element.visitChildren(visit);
    }

    rootElement.visitChildElements(visit);
    final actual = editor;
    if (actual == null ||
        !actual.hardware ||
        !actual.connected ||
        !mapEquals(actual.rawValues, studio.amp.rawValues) ||
        !mapEquals(actual.values, studio.amp.values) ||
        actual.slotKnown != studio.amp.slotKnown ||
        actual.globalEq != studio.amp.config?.globalEq ||
        actual.globalSoak != studio.amp.config?.globalSoak ||
        studio.amp.live) {
      throw StateError('Displayed editor and attached amp diverged.');
    }
    final boundary = rootElement.findRenderObject()! as RenderRepaintBoundary;
    if (boundary.size.isEmpty) {
      throw StateError('No display area: ${boundary.size}');
    }
    final frame = await boundary.toImage();
    try {
      final data = await frame.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('Unable to read frame.');
      await File('${root.path}/$name.png')
          .writeAsBytes(Uint8List.sublistView(data), flush: true);
      stdout.writeln('Verified AMP editor and saved $name frame.');
    } finally {
      frame.dispose();
    }
  }

  bool get mounted => _mounted;
}
