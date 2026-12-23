import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A sheet of glass: see-through, lighter towards the top left, with a bright edge where the light
/// catches it. [blur] also frosts what is behind; that costs a lot, so only small things on phones
/// use it, and never above the video, which Flutter can't blur.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 28, this.blur = false, this.shade = 0, this.tint});

  final Widget child;
  final double radius;
  final bool blur;

  /// Black in the glass, for text above moving pictures.
  final double shade;

  /// Colour in the glass.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final sheet = CustomPaint(painter: _GlassPainter(radius, shade, tint), child: child);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: blur ? BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24), child: sheet) : sheet,
    );
  }
}

class _GlassPainter extends CustomPainter {
  const _GlassPainter(this.radius, this.shade, this.tint);
  final double radius;
  final double shade;
  final Color? tint;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(box, Radius.circular(radius));
    if (shade > 0) canvas.drawRRect(shape, Paint()..color = Colors.black.withValues(alpha: shade));
    if (tint != null) canvas.drawRRect(shape, Paint()..color = tint!.withValues(alpha: 0.3));
    Paint light(List<double> alphas) => Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [for (final a in alphas) Colors.white.withValues(alpha: a)],
      ).createShader(box);
    canvas.drawRRect(shape, light(const [0.2, 0.08, 0.12]));
    canvas.drawRRect(
      shape.deflate(0.6),
      light(const [0.62, 0.1, 0.34])
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) => old.radius != radius || old.shade != shade || old.tint != tint;
}
