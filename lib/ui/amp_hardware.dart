import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Decorative hardware is drawn from geometry, without bundled product images.
/// The painter uses a radius of 45 logical units for all styles.
enum HardwareStyle { dial, selector, switchCap, footswitch, led }

class AmpHardware extends CustomPainter {
  const AmpHardware(
    this.style, {
    this.angle = 0,
    this.active = false,
    this.global = false,
    this.changed = false,
    this.panel = false,
  });

  final HardwareStyle style;
  final double angle;
  final bool active;
  final bool global;
  final bool changed;

  /// More diffuse illumination for the glass faceplate. The standalone
  /// launcher rendering uses a cleaner finish to read at thumbnail sizes.
  final bool panel;

  static const _steel = [
    Color(0xfffefeff),
    Color(0xff838fa5),
    Color(0xffd7e8fe),
    Color(0xff676f7f),
    Color(0xfffefeff),
  ];
  static const _face = [
    Color(0xfff5f6f7),
    Color(0xffcbd7e7),
    Color(0xfff5f9ff),
    Color(0xffc8d3e6),
    Color(0xffffffff),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(radius / 45);
    if (style == HardwareStyle.led) {
      _led(canvas);
      return;
    }
    if (panel) {
      _bezel(canvas);
    } else {
      _launcherRing(canvas);
    }
    switch (style) {
      case HardwareStyle.dial:
        if (panel) {
          _panelDial(canvas);
        } else {
          _dial(canvas);
        }
      case HardwareStyle.selector:
        _selector(canvas);
      case HardwareStyle.switchCap:
        _switch(canvas);
      case HardwareStyle.footswitch:
        _foot(canvas);
      case HardwareStyle.led:
        break;
    }
  }

  // The historical controls have slightly elliptical bezels. Scale only
  // the painting, leaving the full square available for touch and drag.
  void _bezel(Canvas canvas) {
    switch (style) {
      case HardwareStyle.dial:
        canvas.translate(0, -.55);
        canvas.scale(.964, 1.007);
      case HardwareStyle.selector:
        canvas.translate(.46, -.46);
        canvas.scale(1.01);
      case HardwareStyle.footswitch:
        canvas.translate(0, .5);
        canvas.scale(.973, .983);
      case HardwareStyle.switchCap:
      case HardwareStyle.led:
        break;
    }
    final accent = changed
        ? const Color(0xffff941e)
        : global
        ? const Color(0xff7c8895)
        : const Color(0xff1125ce);
    final blur = switch (style) {
      HardwareStyle.switchCap => 20.0,
      HardwareStyle.footswitch => 9.5,
      _ => 6.9,
    };
    canvas.drawCircle(
      Offset.zero,
      45,
      Paint()
        ..color = accent.withValues(alpha: .92)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
    );
    final highlight = changed || global
        ? Color.lerp(accent, Colors.white, .48)!
        : const Color(0xff64a6fa);
    _gradient(
      canvas,
      45,
      RadialGradient(
        colors: [highlight, Color.lerp(highlight, accent, .55)!, accent],
        stops: const [.87, .933, 1],
      ),
    );
    // A narrow specular reflection on the top edge of the rim.
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 44.4),
      -2.26,
      1.38,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = highlight.withValues(alpha: .72),
    );
    final inner = switch (style) {
      HardwareStyle.selector => 40.8,
      HardwareStyle.dial => 40.0,
      HardwareStyle.footswitch => 40.5,
      _ => 39.0,
    };
    _disk(canvas, inner, Colors.black);
  }

  void _launcherRing(Canvas canvas) {
    const accent = Color(0xff1830f6);
    canvas.drawCircle(
      Offset.zero,
      45,
      Paint()
        ..color = accent.withValues(alpha: .95)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    _gradient(
      canvas,
      45,
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(accent, Colors.white, .25)!,
          accent,
          Color.lerp(accent, Colors.black, .24)!,
          accent,
        ],
      ),
    );
    _gradient(
      canvas,
      44,
      RadialGradient(
        colors: [accent, Color.lerp(accent, Colors.white, .32)!, accent],
        stops: const [.82, .915, 1],
      ),
    );
    _disk(canvas, 40, Colors.black);
  }

  void _disk(Canvas canvas, double radius, Color color) =>
      canvas.drawCircle(Offset.zero, radius, Paint()..color = color);

  void _metal(Canvas canvas, double radius, List<Color> colors) {
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = SweepGradient(colors: colors)
            .createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
  }

  void _gradient(Canvas canvas, double radius, Gradient gradient) {
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = gradient.createShader(
          Rect.fromCircle(center: Offset.zero, radius: radius),
        ),
    );
  }

  void _dial(Canvas canvas) {
    _metal(canvas, 39, _steel);
    final groove = Paint()
      ..color = Colors.black38
      ..strokeWidth = .45;
    canvas.save();
    for (var i = 0; i < 120; i++) {
      canvas.drawLine(const Offset(0, -39), const Offset(0, -34), groove);
      canvas.rotate(math.pi / 60);
    }
    canvas.restore();
    canvas.translate(0, 3);
    _disk(canvas, 36, const Color(0xff1d2637));
    _metal(canvas, 35, _steel);
    _gradient(
      canvas,
      32,
      const LinearGradient(
        begin: Alignment(-.25, 1),
        end: Alignment(.4, -1),
        colors: _face,
      ),
    );
    canvas.drawCircle(
      Offset.zero,
      30,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white54
        ..strokeWidth = .65,
    );
    canvas.translate(26 * math.sin(angle), -26 * math.cos(angle));
    _metal(canvas, 4.6, const [
      Color(0xff5e626a),
      Color(0xffe2e9f6),
      Color(0xff282a2f),
      Color(0xffa6aec1),
      Color(0xff5e626a),
    ]);
  }

  // The face, bezel and indicator have different centers. A shallow
  // perspective shift exposes the ribbed top edge of the control.
  void _panelDial(Canvas canvas) {
    _metal(canvas, 39.0, const [
      Color(0xffadbed8),
      Color(0xffdae4fa),
      Color(0xff535c69),
      Color(0xff444d59),
      Color(0xff8b9ab5),
      Color(0xffb4bfd0),
      Color(0xff7486a0),
      Color(0xffadbed8),
    ]);
    canvas.save();
    canvas.rotate(-.97);
    final groove = Paint()
      ..color = Colors.black38
      ..strokeWidth = .45;
    for (var i = 0; i < 43; i++) {
      canvas.drawLine(const Offset(0, -39.2), const Offset(0, -33), groove);
      canvas.rotate(.046);
    }
    canvas.restore();
    canvas.translate(0, 2.7);
    _disk(canvas, 36.8, const Color(0xff30343d));
    _metal(canvas, 35.3, const [
      Color(0xff474e5c),
      Color(0xffd7e0f0),
      Color(0xfff5f7fb),
      Color(0xff414858),
      Color(0xff565a61),
      Color(0xff50545a),
      Color(0xfff0f5ff),
      Color(0xff474e5c),
    ]);
    canvas.translate(-.35, -.8);
    _gradient(
      canvas,
      32.6,
      const LinearGradient(
        begin: Alignment(.5, -1),
        end: Alignment(-.35, 1),
        colors: [
          Color(0xffe9ebf0),
          Color(0xffd4dde9),
          Color(0xffc6d4e7),
          Color(0xffd2e0ee),
          Color(0xffedf0f4),
          Color(0xffedf0f4),
        ],
        stops: [0, .26, .44, .56, .81, 1],
      ),
    );
    // Soft broken highlights on the brushed center, clipped to the cap.
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 32)),
    );
    final shine = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < 6; i++) {
      final y = -16 + 5.0 * i;
      canvas.drawPath(
        Path()
          ..moveTo(-36, y)
          ..cubicTo(8, y - 8, 2, y + 8, 34, y + 12),
        shine
          ..strokeWidth = .5 + i * .28
          ..color = const Color(0x19ffffff),
      );
    }
    canvas.restore();
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 31.6),
      -2.9,
      2.87,
      false,
      shine
        ..strokeWidth = .9
        ..color = Colors.white54,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 31.6),
      .68,
      1.77,
      false,
      shine
        ..strokeWidth = .55
        ..color = Colors.black26,
    );
    canvas.translate(24.3 * math.sin(angle), -23.4 * math.cos(angle) + 1.6);
    _metal(canvas, 4.45, const [
      Color(0xffaab2bf),
      Color(0xfff3f7fb),
      Color(0xff31343e),
      Color(0xff777f8b),
      Color(0xfff7fbff),
      Color(0xff454b53),
      Color(0xffaab2bf),
    ]);
    canvas.drawCircle(
      const Offset(-1, -1.2),
      2.5,
      Paint()..color = Colors.black26,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 4),
      2.3,
      1.8,
      false,
      shine
        ..strokeWidth = .65
        ..color = Colors.black45,
    );
  }

  void _selector(Canvas canvas) {
    canvas.rotate(angle);
    _gradient(
      canvas,
      39.0,
      const RadialGradient(
        center: Alignment(-.53, -.10),
        radius: .84,
        colors: [
          Color(0xff676d70),
          Color(0xff2c2d30),
          Color(0xff191a1d),
          Color(0xff5484a4),
        ],
      ),
    );
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 39)),
    );
    canvas.drawRect(
      const Rect.fromLTWH(-14, -41, 28, 82),
      Paint()..color = const Color(0xff2e3031),
    );
    canvas.drawRect(
      const Rect.fromLTWH(-14, -41, 28, 26),
      Paint()..color = const Color(0xff485763),
    );
    canvas.drawRect(
      const Rect.fromLTWH(-2.4, -41, 2.6, 26),
      Paint()..color = Colors.white,
    );
    canvas.drawLine(
      const Offset(14, -41),
      const Offset(14, 41),
      Paint()
        ..color = const Color(0xff6cd9ff)
        ..strokeWidth = 1.6,
    );
  }

  void _switch(Canvas canvas) {
    _metal(canvas, 39, const [
      Color(0xff43556f),
      Color(0xff13243c),
      Color(0xff173150),
      Color(0xff6587a9),
      Color(0xff43556f),
    ]);
    _disk(canvas, 35, const Color(0xff13273c));
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 32),
      -2.36,
      1.57,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = active ? Colors.white70 : Colors.white24,
    );
    _gradient(
      canvas,
      active ? 32 : 29,
      RadialGradient(
        colors: active
            ? const [Color(0xffb1faff), Color(0xff51c7dd), Color(0xff387d9c)]
            : const [Color(0xff192a42), Color(0xff1c344f), Color(0xff0c1625)],
      ),
    );
    // The switches have a square insert with four reflecting edges.
    for (var i = 0; i < 4; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-8, -35, 16, 20),
          const Radius.circular(4),
        ),
        Paint()..color = active ? Colors.white24 : const Color(0x10ffffff),
      );
      canvas.rotate(math.pi / 2);
    }
    canvas.drawRect(
      const Rect.fromLTWH(-22, -22, 44, 44),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = active ? Colors.white38 : Colors.white12,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 30),
      -2.45,
      1.8,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white24,
    );
  }

  void _foot(Canvas canvas) {
    _disk(canvas, 38, const Color(0xffc7d1df));
    final nut = Path();
    for (var i = 0; i < 6; i++) {
      final p = Offset.fromDirection(i * math.pi / 3, 36);
      if (i == 0) {
        nut.moveTo(p.dx, p.dy);
      } else {
        nut.lineTo(p.dx, p.dy);
      }
    }
    nut.close();
    canvas.drawPath(nut, Paint()..color = const Color(0xffd1d7e2));
    canvas.drawPath(
      nut,
      Paint()
        ..color = Colors.black87
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    _disk(canvas, 26, const Color(0xff313947));
    _metal(canvas, 24.5, _steel);
    canvas.translate(0, 4);
    _metal(canvas, 22, _steel);
    _disk(canvas, 19, const Color(0xffcdd6e5));
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 20),
      -2.88,
      2.62,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.black54
        ..strokeWidth = 1.7,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 19.5),
      .35,
      2.60,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white70
        ..strokeWidth = 1.8,
    );
  }

  void _led(Canvas canvas) {
    if (active) {
      canvas.drawCircle(
        Offset.zero,
        43,
        Paint()
          ..color = const Color(0xffee0000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      );
    }
    _gradient(
      canvas,
      42,
      RadialGradient(
        colors: active
            ? const [Color(0xffff7272), Color(0xffff0000), Color(0xff930000)]
            : const [Color(0xff740303), Color(0xff280000)],
      ),
    );
    canvas.drawCircle(
      const Offset(-12, -20),
      8,
      Paint()..color = Colors.white54,
    );
  }

  @override
  bool shouldRepaint(AmpHardware oldDelegate) =>
      style != oldDelegate.style ||
      panel != oldDelegate.panel ||
      angle != oldDelegate.angle ||
      active != oldDelegate.active ||
      global != oldDelegate.global ||
      changed != oldDelegate.changed;
}

/// Line drawings remain legible without relying on a system icon font.
class SpeakerSymbol extends CustomPainter {
  const SpeakerSymbol(this.color, {this.jack = false});

  final Color color;
  final bool jack;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = jack ? 1.35 : 1.9
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    if (jack) {
      canvas.drawPath(
        Path()
          ..moveTo(1, 14)
          ..lineTo(3, 12)
          ..lineTo(6, 13)
          ..lineTo(20, 13)
          ..lineTo(20, 10)
          ..lineTo(44, 10)
          ..lineTo(44, 12)
          ..lineTo(50, 12)
          ..lineTo(50, 13)
          ..lineTo(63, 13)
          ..moveTo(1, 14)
          ..lineTo(3, 16)
          ..lineTo(6, 15)
          ..lineTo(20, 15)
          ..lineTo(20, 18)
          ..lineTo(44, 18)
          ..lineTo(44, 16)
          ..lineTo(50, 16)
          ..lineTo(50, 15)
          ..lineTo(63, 15)
          ..moveTo(6, 13)
          ..lineTo(6, 15)
          ..moveTo(38, 10)
          ..lineTo(38, 18)
          ..moveTo(41, 10)
          ..lineTo(41, 18)
          ..moveTo(44, 10)
          ..lineTo(44, 18)
          ..moveTo(20, 6)
          ..lineTo(48, 22)
          ..moveTo(48, 6)
          ..lineTo(20, 22),
        pen,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(3, 11)
          ..lineTo(8, 11)
          ..lineTo(16, 3)
          ..lineTo(16, 25)
          ..lineTo(8, 17)
          ..lineTo(3, 17)
          ..close()
          ..moveTo(2, 4)
          ..lineTo(22, 24)
          ..moveTo(2, 24)
          ..lineTo(22, 4),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(SpeakerSymbol oldDelegate) =>
      jack != oldDelegate.jack || color != oldDelegate.color;
}
