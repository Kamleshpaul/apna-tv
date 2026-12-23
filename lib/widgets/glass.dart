import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Liquid glass: nearly clear, with a hair of light running round its edge. [blur] also frosts
/// what is behind; that costs a lot, so only what floats above pictures on phones uses it, and
/// never above the video, which Flutter can't blur. On the wallpaper, soft as it is, glass looks
/// the same without.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = Tok.panelRadius,
    this.blur = false,
    this.shade = 0,
    this.light = 0.1,
  });

  final Widget child;
  final double radius;
  final bool blur;

  /// Black in the glass, for text above bright or moving pictures.
  final double shade;

  /// White in the glass.
  final double light;

  @override
  Widget build(BuildContext context) {
    final sheet = CustomPaint(painter: _GlassPainter(radius, shade, light), child: child);
    if (!blur) return sheet;
    return ClipPath(
      clipper: ShapeBorderClipper(shape: Tok.shape(radius)),
      child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22), child: sheet),
    );
  }
}

class _GlassPainter extends CustomPainter {
  const _GlassPainter(this.radius, this.shade, this.light);
  final double radius;
  final double shade;
  final double light;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    Path at(double inset) => Tok.shape(radius - inset).getOuterPath(box.deflate(inset));
    final whole = at(0);
    if (shade > 0) canvas.drawPath(whole, Paint()..color = Colors.black.withValues(alpha: shade));
    canvas.drawPath(whole, Paint()..color = Colors.white.withValues(alpha: light));
    if (lite) {
      canvas.drawPath(
        at(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(alpha: 0.24),
      );
      return;
    }
    // Light comes from above left and leaves below right; the inner line is the glass's thickness.
    void edge(double inset, double width, List<double> strengths) => canvas.drawPath(
      at(inset),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [for (final s in strengths) Colors.white.withValues(alpha: s)],
        ).createShader(box),
    );
    edge(2, 3, const [0.09, 0, 0, 0.06]);
    edge(0.5, 1, const [0.55, 0.16, 0.14, 0.42]);
  }

  @override
  bool shouldRepaint(_GlassPainter old) => old.radius != radius || old.shade != shade || old.light != light;
}
