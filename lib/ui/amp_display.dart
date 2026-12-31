import 'dart:math' as math;
import 'dart:ui' as ui show Gradient;

import 'package:material_ui/material_ui.dart';

/// A recessed tinted window with a line-segment readout. The number stays
/// left-aligned as the patch title changes, even for three-digit slots.
class AmpDisplay extends StatelessWidget {
  const AmpDisplay(
    this.text, {
    super.key,
    this.number,
    this.grain = false,
    this.marker = false,
  });

  final String text;
  final int? number;
  final bool grain, marker;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xff130000),
            Color(0xff510707),
            Color(0xff530707),
            Color(0xff510707),
            Color(0xff150000),
          ],
          stops: [0, .11, .5, .88, 1],
        ),
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Colors.black54,
              Colors.transparent,
              Colors.transparent,
              Colors.black54,
            ],
            stops: [0, .04, .96, 1],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Repeating low-contrast ridges model the tinted display cover.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment(-.93, -.89),
                  tileMode: TileMode.mirror,
                  colors: [Color(0x04000000), Color(0x00ffffff)],
                ),
              ),
            ),
            if (grain) const CustomPaint(painter: _FrostedGlass()),
            if (number != null)
              Positioned(
                top: 0,
                bottom: 0,
                width: 68,
                left: grain ? 10 : 16,
                child: SegmentText('$number', left: true),
              ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: number == null ? 6 : 80,
              ),
              child: Transform.translate(
                offset: Offset(
                  number != null ? 1.3 : (text.length > 4 ? -3 : 0),
                  0,
                ),
                child: SegmentText(marker ? '$text *' : text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A repeatable fine-grain diffuser on the original model's red windows.
class _FrostedGlass extends CustomPainter {
  const _FrostedGlass();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    for (final angle in [0.31, 1.94]) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset.fromDirection(angle, 4.3),
            const [
              Color(0x0a000000),
              Color(0x06ff2200),
              Color(0x0c000000),
              Color(0x08ff1100),
            ],
            const [0, .3, .64, 1],
            TileMode.mirror,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_FrostedGlass oldDelegate) => false;
}

/// Uses the same segment design for the LCD window and knob value overlays.
/// Unsupported characters fall back to the platform font for the whole line.
class SegmentText extends StatelessWidget {
  const SegmentText(
    this.text, {
    super.key,
    this.left = false,
    this.color = const Color(0xffd80000),
  });

  final String text;
  final bool left;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final line = text.toUpperCase();
    if (line.split('').any((char) => !_Segments.glyphs.containsKey(char))) {
      return FractionallySizedBox(
        heightFactor: .68,
        child: FittedBox(
          child: Text(
            line,
            style: TextStyle(color: color, fontFamily: 'monospace'),
            maxLines: 1,
          ),
        ),
      );
    }
    return CustomPaint(painter: _Segments(line, color, left));
  }
}

class _Segments extends CustomPainter {
  const _Segments(this.text, this.color, this.left);

  final String text;
  final Color color;
  final bool left;

  // Segments are indexed on a 10 x 18 grid. Corners are beveled to
  // preserve a visible gap where segments meet.
  static const strokes = <String, (double, double, double, double)>{
    'a': (0, 0, 10, 0),
    'b': (10, 0, 10, 9),
    'c': (10, 9, 10, 18),
    'd': (0, 18, 10, 18),
    'e': (0, 9, 0, 18),
    'f': (0, 0, 0, 9),
    'g': (0, 9, 10, 9),
    'h': (0, 0, 5, 9),
    'i': (5, 0, 5, 9),
    'j': (10, 0, 5, 9),
    'k': (5, 9, 10, 18),
    'l': (5, 9, 5, 18),
    'm': (0, 18, 5, 9),
    'n': (0, 9, 5, 9),
    'o': (5, 9, 10, 9),
    'p': (0, 18, 1, 18),
    'q': (1.5, 5, 5, -1),
    'u': (5, -1, 5, 9),
    'v': (5, 9, 5, 19),
    'w': (3, 7, 7, 11),
    'x': (3, 11, 7, 7),
    'r': (5, 0, 5, 4),
    's': (0, 6, 1, 6),
    't': (0, 12, 1, 12),
  };

  static const glyphs = <String, String>{
    '0': 'abcdef',
    '1': 'quv',
    '2': 'abged',
    '3': 'abgcd',
    '4': 'fgbc',
    '5': 'afgcd',
    '6': 'afgecd',
    '7': 'abc',
    '8': 'abcdefg',
    '9': 'abfgcd',
    'A': 'abcefg',
    'B': 'abcdgil',
    'C': 'afed',
    'D': 'abcdil',
    'E': 'afged',
    'F': 'afge',
    'G': 'afedco',
    'H': 'febcg',
    'I': 'il',
    'J': 'bcde',
    'K': 'fenjk',
    'L': 'fed',
    'M': 'fehjbc',
    'N': 'fehkbc',
    'O': 'abcdef',
    'P': 'abfeg',
    'Q': 'abcdefk',
    'R': 'abfegk',
    'S': 'afgcd',
    'T': 'ail',
    'U': 'febcd',
    'V': 'fejm',
    'W': 'femkbc',
    'X': 'hjmk',
    'Y': 'hjl',
    'Z': 'ajmd',
    ' ': '',
    '-': 'g',
    '_': 'd',
    '.': 'p',
    '/': 'jm',
    '+': 'gil',
    "'": 'r',
    ':': 'st',
    '*': 'wx',
  };

  double _width(String char) => switch (char) {
    'I' => 4.45,
    'E' || 'L' || 'T' => 11.6,
    '1' || '*' => 8,
    ' ' => 7.8,
    '.' || ':' || "'" => 5,
    _ => 13.3,
  };

  @override
  void paint(Canvas canvas, Size size) {
    if (text.isEmpty) return;
    final chars = text.split('');
    final width = chars.fold<double>(0, (sum, char) => sum + _width(char));
    final heightScale = math.min(size.height / 36, size.width / width);
    final scale = color == Colors.black ? .89 * heightScale : heightScale;
    canvas.translate(
      left ? 0 : (size.width - scale * width) / 2,
      size.height / 2 - heightScale * 9,
    );
    canvas.scale(scale, heightScale);
    final paint = Paint()..color = color;
    final thickness = color == Colors.black ? 1.2 : 1.29;
    for (final char in chars) {
      canvas.save();
      canvas.translate(_width(char) / 2, 0);
      // Open-ended glyphs on the display have shorter horizontal strokes.
      if ('ELT'.contains(char)) canvas.scale(.85, 1);
      canvas.translate(-5, 0);
      for (final segment in glyphs[char]!.split('')) {
        final (x, y, endX, endY) = strokes[segment]!;
        final length = (Offset(endX, endY) - Offset(x, y)).distance;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(math.atan2(endY - y, endX - x));
        if (length < 2) {
          canvas.drawCircle(Offset.zero, 1.2, paint);
        } else {
          canvas.drawPath(
            Path()
              ..moveTo(.12, 0)
              ..lineTo(1.3, -thickness)
              ..lineTo(length - 1.3, -thickness)
              ..lineTo(length - .12, 0)
              ..lineTo(length - 1.3, thickness)
              ..lineTo(1.3, thickness)
              ..close(),
            paint,
          );
        }
        canvas.restore();
      }
      canvas.restore();
      canvas.translate(_width(char), 0);
    }
  }

  @override
  bool shouldRepaint(_Segments oldDelegate) =>
      text != oldDelegate.text ||
      color != oldDelegate.color ||
      left != oldDelegate.left;
}
