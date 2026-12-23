import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme.dart';

/// A sheet of glass: see-through, with a thin lighter edge. [blur] also frosts what is behind; that costs a lot, so only small things on phones
/// use it, and never above the video, which Flutter can't blur.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = Tok.panelRadius, this.blur = false, this.shade = 0, this.tint});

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
    canvas.drawRRect(shape, Paint()..color = Colors.white.withValues(alpha: 0.12));
    canvas.drawRRect(
      shape.deflate(0.5),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) => old.radius != radius || old.shade != shade || old.tint != tint;
}
