import 'package:material_ui/material_ui.dart';

import 'feedback_button.dart';

/// Workflow descriptions vary with available host features.
class AmpHelpCopy {
  const AmpHelpCopy({
    required this.transfer,
    required this.memory,
    required this.store,
    required this.compare,
    required this.settings,
  });
  final String transfer, memory, store, compare, settings;
}

/// Reference help balloons anchor to controls in the landscape design grid.
/// On phones and at enlarged text sizes, the notes become a scrollable list.
class AmpHelp extends StatelessWidget {
  const AmpHelp({
    super.key,
    required this.compact,
    required this.onDismiss,
    required this.onGuide,
    this.copy,
  });

  final AmpHelpCopy? copy;
  final bool compact;
  final VoidCallback onDismiss, onGuide;

  @override
  Widget build(BuildContext context) {
    final tips = [
      'Back up the selected AMP or APP memory to the library.',
      copy?.transfer ?? 'Transfer the saved APP bank to AMP. Simulator applies changes immediately. For a physical amp, review the backup and changed slots before restoring.',
      'In AMP, tap the top display, choose a preset and tap Preview to browse locally. BANK stages a bank. PRESET and A–D can recall immediately, even with Live off. In a writable APP library, hold a display for three seconds to edit the name or author. Press Return to save. Names stay in the app.',
      copy?.memory ?? 'Choose AMP to view the current amplifier settings or APP to edit a sound in the library. Select Global Settings to connect a device or audition an APP sound without storing it.',
      'Tap twice to set the delay interval, or tap the red BPM display to enter beats per minute. With Show Values active, the Time knob reads milliseconds.',
      copy?.store ?? 'Hold STORE for three seconds to save the current slot. AMP needs a known slot. To copy elsewhere, tap STORE once. This turns off Live. Choose APP or AMP, then browse with BANK or PRESET and select A–D or a list entry. Tap STORE again or move a knob to cancel.\n\nSimulator saves directly. On a physical amp, check the destination after the backup and confirm the overwrite.',
      copy?.compare ?? 'Tap COMPARE to see saved values. Orange rings mark differences. Tap again to return to your edit. A temporary reference such as COMPARE 24B disables STORE. Hold COMPARE for three seconds to compare all 128 slots.\n\nIf a known AMP slot changed since the last backup, hold STORE for three seconds. With COMPARE off, choose Continue to copy the stored tone to APP. With COMPARE on, Simulator restores the earlier tone immediately. For a physical amp, review the restore first.',
      'A lit jack means no plug at the amp. Check the cabinet end yourself before using Power Soak.',
      'Show knob values as percentages, except delay time in milliseconds.',
      copy?.settings ?? 'Set MIDI options and global modes here. With Global EQ enabled, gray rings mark Presence and Resonance. Use the Power Soak option to share the setting across presets.',
    ];

    final list = compact || MediaQuery.textScalerOf(context).scale(13) > 14;
    Widget text(int index) => Text(
      tips[index],
      style: TextStyle(
        fontSize: list ? 15 : 13,
        height: 1.22,
        color: Colors.white,
        fontWeight: list ? FontWeight.normal : FontWeight.w600,
      ),
    );
    Widget tip(int index, [Offset? pointer]) => CustomPaint(
      painter: _Balloon(pointer),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: list
            ? text(index)
            : LayoutBuilder(
                builder: (context, bounds) => FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Align(
                    widthFactor: .84,
                    child: Transform.scale(
                      scaleX: .84,
                      child: SizedBox(
                        width: bounds.maxWidth / .84,
                        child: text(index),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
    final actionStyle = OutlinedButton.styleFrom(
      backgroundColor: Colors.black87,
      foregroundColor: const Color(0xff66c6ff),
      side: const BorderSide(color: _border),
      shape: const RoundedRectangleBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    final feedback = FeedbackButton(style: actionStyle);
    final docs = OutlinedButton(
      style: actionStyle,
      onPressed: onGuide,
      child: const FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('Search amplifier documentation'),
      ),
    );
    if (list) {
      return ColoredBox(
        color: Colors.black54,
        child: ListView(
          padding: const EdgeInsets.all(10),
          children: [
            docs,
            feedback,
            for (var i = 0; i < tips.length; i++)
              Padding(padding: const EdgeInsets.only(top: 8), child: tip(i)),
          ],
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
          ),
        ),
        // The y coordinates exclude the 45-point navigation bar.
        for (final (i, x, y, w, h, targetX, targetY) in const [
          (0, 70, 35, 220, 37, 42, 50),
          (1, 70, 86, 220, 84, 42, 110),
          (2, 316, 84, 479, 87, 348, 56),
          (3, 831, 212, 164, 122, 939, 141),
          (4, 464, 280, 332, 54, 535, 211),
          (5, 15, 370, 414, 139, 312, 658),
          (6, 463, 370, 332, 222, 489, 658),
          (7, 831, 370, 164, 121, 840, 562),
          (8, 70, 533, 220, 37, 42, 557),
          (9, 70, 587, 220, 83, 42, 605),
        ])
          Positioned(
            left: x.toDouble(),
            top: y.toDouble(),
            width: w.toDouble(),
            height: h.toDouble(),
            child: tip(
              i,
              Offset((targetX - x).toDouble(), (targetY - y).toDouble()),
            ),
          ),
        Positioned(left: 211, top: 269, width: 239, height: 38, child: docs),
        Positioned(left: 70, top: 269, width: 131, height: 38, child: feedback),
      ],
    );
  }
}

const _border = Color(0xff34b9e4);

class _Balloon extends CustomPainter {
  const _Balloon(this.target);
  final Offset? target;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final tip = target;
    final path = Path()..moveTo(0, 0);
    if (tip != null && tip.dy < 0 && tip.dx > 0) {
      path
        ..lineTo(tip.dx - 5, 0)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tip.dx + 5, 0);
    }
    path
      ..lineTo(w, 0)
      ..lineTo(w, h);
    if (tip != null && tip.dy > h && tip.dx > 0) {
      path
        ..lineTo(tip.dx + 5, h)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tip.dx - 5, h);
    }
    path.lineTo(0, h);
    if (tip != null && tip.dx < 0) {
      final y = tip.dy.clamp(12.0, h - 12);
      path
        ..lineTo(0, y + 5)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(0, y - 5);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = Colors.black87);
    canvas.drawPath(
      path,
      Paint()
        ..color = _border
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_Balloon oldDelegate) => target != oldDelegate.target;
}
