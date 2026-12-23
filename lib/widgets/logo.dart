import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// The Apna TV logo, drawn from a handful of pen strokes: a glowing screen with the letter अ.
///
/// The strokes are written down once, here. The app paints them (and can write them stroke by
/// stroke), and `tool/make_logo.dart` turns the same strokes into the launcher icon and banner.
abstract final class Logo {
  /// The mark lives in a 100 × 100 box.
  static const screen = Rect.fromLTRB(4, 12, 96, 78);
  static const screenRadius = 17.0;
  static const stand = 'M35,89 L65,89';
  static const standWidth = 7.0;

  /// अ in the order it is written by hand.
  static const letter = [
    'M27,33 C30,24 48,23 48,34 C48,41 42,44 36,44',
    'M36,44 C46,44 51,49 51,55 C51,68 31,70 25,59',
    'M50.6,52 C56,53 62,50 69,46',
    'M69,27 L69,66',
    'M59,27 L78,27',
  ];
  static const letterWidth = 8.0;

  /// "Apna TV", capitals 70 high, standing on y = 70.
  static const word = [
    'M0,70 L25,0 L50,70',
    'M10,47 L40,47',
    'M72,24 L72,92',
    'M72,47 C72,16 114,16 114,47 C114,78 72,78 72,47',
    'M137,24 L137,70',
    'M137,46 C137,16 175,16 175,46 L175,70',
    'M240,47 C240,16 198,16 198,47 C198,78 240,78 240,47',
    'M240,24 L240,70',
    'M284,0 L334,0',
    'M309,0 L309,70',
    'M350,0 L375,70 L400,0',
  ];
  static const wordWidth = 11.0;
  static const wordSize = Size(400, 92);

  static const light = Color(0xFFFFCF6B);
  static const deep = Color(0xFFF09A2E);
  static const ink = Color(0xFF17110A);

  /// A path from the few commands used above: absolute M, L and C.
  static Path path(String data) {
    final path = Path();
    for (final m in RegExp(r'([MLC])([^MLC]*)').allMatches(data)) {
      final n = [for (final x in RegExp(r'-?[\d.]+').allMatches(m[2]!)) double.parse(x[0]!)];
      switch (m[1]) {
        case 'M':
          path.moveTo(n[0], n[1]);
        case 'L':
          path.lineTo(n[0], n[1]);
        default:
          path.cubicTo(n[0], n[1], n[2], n[3], n[4], n[5]);
      }
    }
    return path;
  }

  /// Writes [strokes] one after the other; [t] from 0 (nothing) to 1 (all of them).
  static void write(Canvas canvas, List<Path> strokes, Paint paint, double t) {
    if (t <= 0) return;
    if (t >= 1) {
      for (final s in strokes) {
        canvas.drawPath(s, paint);
      }
      return;
    }
    final metrics = [for (final s in strokes) ...s.computeMetrics()];
    var left = metrics.fold(0.0, (sum, m) => sum + m.length) * t;
    for (final m in metrics) {
      if (left <= 0) return;
      canvas.drawPath(m.extractPath(0, min(left, m.length)), paint);
      left -= m.length;
    }
  }

  static final _letter = [for (final s in letter) path(s)];
  static final _stand = path(stand);
  static final _word = [for (final s in word) path(s)];

  static Paint _pen(double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  /// Paints the mark into a square of [size]. [power] switches the screen on like an old set: a
  /// bright line that opens up; [written] is how much of the letter is there.
  static void paintMark(Canvas canvas, double size, {double power = 1, double written = 1, double glow = 0}) {
    canvas.save();
    canvas.scale(size / 100);
    final wide = Curves.easeOutCubic.transform((power / 0.45).clamp(0, 1));
    final tall = Curves.easeOutBack.transform(((power - 0.35) / 0.65).clamp(0, 1));
    if (wide > 0) {
      final rect = Rect.fromCenter(
        center: screen.center,
        width: screen.width * wide,
        height: max(3, screen.height * tall),
      );
      final shape = RRect.fromRectAndRadius(rect, Radius.circular(min(screenRadius, rect.shortestSide / 2)));
      if (glow > 0) {
        canvas.drawRRect(
          shape,
          Paint()
            ..color = deep.withValues(alpha: 0.55 * glow)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
        );
      }
      canvas.drawRRect(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(screen.topLeft, screen.bottomRight, [
            Color.lerp(Colors.white, light, tall.clamp(0, 1))!,
            Color.lerp(Colors.white, deep, tall.clamp(0, 1))!,
          ]),
      );
      if (tall > 0) {
        final reach = Offset((_standLine.width / 2) * tall.clamp(0, 1), 0);
        canvas.drawLine(_standLine.center - reach, _standLine.center + reach, _pen(standWidth)..color = deep);
      }
    }
    write(canvas, _letter, _pen(letterWidth)..color = ink, written);
    canvas.restore();
  }

  static final _standLine = _stand.getBounds();

  /// Paints "Apna TV" as wide as [width], including the thickness of the strokes.
  static void paintWord(Canvas canvas, double width, Color color, {double written = 1}) {
    canvas.save();
    canvas.scale(width / (wordSize.width + wordWidth));
    canvas.translate(wordWidth / 2, wordWidth / 2);
    write(canvas, _word, _pen(wordWidth)..color = color, written);
    canvas.restore();
  }

  static double wordHeight(double width) => width * (wordSize.height + wordWidth) / (wordSize.width + wordWidth);
}

/// The logo at rest.
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _LogoPainter(power: 1, written: 1));
}

/// "Apna TV" in the logo's own letters.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.width = 96, this.color = Tok.text});
  final double width;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Apna TV',
    child: CustomPaint(size: Size(width, Logo.wordHeight(width)), painter: _WordPainter(color, 1)),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter({required this.power, required this.written, this.glow = 0});
  final double power;
  final double written;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) =>
      Logo.paintMark(canvas, size.shortestSide, power: power, written: written, glow: glow);

  @override
  bool shouldRepaint(_LogoPainter old) => old.power != power || old.written != written || old.glow != glow;
}

class _WordPainter extends CustomPainter {
  const _WordPainter(this.color, this.written);
  final Color color;
  final double written;

  @override
  void paint(Canvas canvas, Size size) => Logo.paintWord(canvas, size.width, color, written: written);

  @override
  bool shouldRepaint(_WordPainter old) => old.written != written || old.color != color;
}

/// Plays once over [child] when the app starts: the screen switches on, अ is written, then the
/// name. The app underneath is already loading. A tap skips it.
class LogoIntro extends StatefulWidget {
  const LogoIntro({super.key, required this.child});
  final Widget child;

  @override
  State<LogoIntro> createState() => _LogoIntroState();
}

class _LogoIntroState extends State<LogoIntro> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900));
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s.isCompleted) setState(() => _done = true);
    });
    _c.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _done = true;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _part(double from, double to, [Curve curve = Curves.easeInOut]) =>
      Interval(from, to, curve: curve).transform(_c.value);

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (!_done)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _c.value < 0.84 ? _c.forward(from: 0.84) : null,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final out = _part(0.86, 1, Curves.easeInCubic);
                return Opacity(
                  opacity: 1 - out,
                  child: ColoredBox(
                    color: Tok.bg,
                    child: Transform.scale(
                      scale: 1 + out * 0.35,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CustomPaint(
                            size: const Size.square(132),
                            painter: _LogoPainter(
                              power: _part(0, 0.32, Curves.linear),
                              written: _part(0.24, 0.62),
                              glow: _part(0.1, 0.5),
                            ),
                          ),
                          const SizedBox(height: 26),
                          CustomPaint(
                            size: Size(150, Logo.wordHeight(150)),
                            painter: _WordPainter(Tok.text, _part(0.4, 0.78)),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
    ],
  );
}
