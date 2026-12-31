import 'package:flutter/widgets.dart';

/// Original lettering in a fixed horizontal design space. The strokes scale
/// together, including the metal edge, without depending on installed fonts.
class MeisterWordmark extends StatelessWidget {
  const MeisterWordmark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'OpenMeister Deluxe 40',
    image: true,
    textDirection: TextDirection.ltr,
    child: const SizedBox(
      width: 312,
      height: 50,
      child: CustomPaint(painter: _Script()),
    ),
  );
}

class _Script extends CustomPainter {
  const _Script();

  // The short returning loop is shared by all four lowercase e's.
  static Path _loop(double x) => Path()
    ..moveTo(x, 34)
    ..cubicTo(x + 15, 30, x + 18, 18, x + 8, 25)
    ..cubicTo(x - 5, 34, x - 5, 49, x + 18, 31);

  static Path _lettering() {
    final p = Path()
      // Open
      ..moveTo(29, 12)
      ..cubicTo(18, 7, -5, 41, 9, 42)
      ..cubicTo(24, 43, 47, 0, 25, 12)
      ..cubicTo(9, 21, 19, 41, 40, 24)
      ..lineTo(19, 58)
      ..cubicTo(27, 44, 43, 19, 49, 24)
      ..cubicTo(54, 28, 36, 46, 34, 39)
      ..quadraticBezierTo(43, 41, 57, 31)
      ..addPath(_loop(56), Offset.zero)
      ..lineTo(76, 26)
      ..moveTo(78, 24)
      ..lineTo(67, 41)
      ..cubicTo(91, 17, 95, 21, 84, 34)
      ..quadraticBezierTo(75, 49, 100, 31)
      // Meister
      ..moveTo(97, 29)
      ..cubicTo(122, -5, 120, 9, 91, 44)
      ..quadraticBezierTo(113, 19, 128, 10)
      ..lineTo(108, 40)
      ..cubicTo(124, 22, 151, -1, 140, 13)
      ..cubicTo(109, 55, 130, 40, 141, 31)
      ..addPath(_loop(140), Offset.zero)
      ..moveTo(163, 23)
      ..cubicTo(142, 52, 163, 39, 178, 23)
      ..moveTo(168, 15)
      ..lineTo(170, 13)
      ..moveTo(181, 21)
      ..cubicTo(173, 23, 184, 47, 166, 40)
      ..quadraticBezierTo(182, 36, 191, 29)
      ..moveTo(205, 11)
      ..cubicTo(173, 54, 189, 41, 206, 30)
      ..moveTo(185, 23)
      ..lineTo(211, 20)
      ..addPath(_loop(204), Offset.zero)
      ..cubicTo(234, 18, 218, 22, 222, 27)
      ..quadraticBezierTo(224, 29, 234, 24)
      ..cubicTo(210, 50, 234, 38, 244, 31)
      // Deluxe
      ..moveTo(277, 14)
      ..lineTo(257, 44)
      ..moveTo(257, 24)
      ..cubicTo(255, 13, 294, 0, 294, 16)
      ..cubicTo(294, 32, 252, 47, 252, 38)
      ..quadraticBezierTo(258, 32, 288, 34)
      ..addPath(_loop(288), Offset.zero)
      ..cubicTo(340, 4, 322, 3, 306, 30)
      ..quadraticBezierTo(293, 54, 327, 24)
      ..cubicTo(311, 46, 323, 45, 341, 24)
      ..quadraticBezierTo(320, 54, 353, 26)
      ..moveTo(351, 24)
      ..cubicTo(359, 26, 347, 53, 372, 30)
      ..moveTo(369, 22)
      ..lineTo(342, 43)
      ..addPath(_loop(370), Offset.zero);
    // 40
    final digits = Path()
      ..moveTo(400, 12)
      ..lineTo(389, 32)
      ..lineTo(418, 21)
      ..moveTo(421, 10)
      ..lineTo(398, 46)
      ..moveTo(439, 15)
      ..cubicTo(425, 14, 403, 54, 425, 39)
      ..cubicTo(439, 30, 454, 3, 434, 17);
    return p..addPath(digits, const Offset(20, 0));
  }

  static final _path = _lettering();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 475, size.height / 72);
    canvas.translate(0, 7);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 4.5
      ..color = const Color(0xff05080e);
    canvas.drawPath(_path.shift(const Offset(0, 1.7)), pen);
    pen
      ..strokeWidth = 3.2
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xffabb5c6),
          Color(0xffffffff),
          Color(0xffd2dae7),
          Color(0xfff7f8fa),
          Color(0xff8696ad),
        ],
        stops: [0, 0.32, 0.55, 0.75, 1],
      ).createShader(const Rect.fromLTWH(0, 7, 450, 44));
    canvas.drawPath(_path, pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Script oldDelegate) => false;
}
