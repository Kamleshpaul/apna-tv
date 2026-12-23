import 'dart:math';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'glass.dart';
import 'page_scroll.dart';

/// How things move in the app: quick to answer, soft to stop.
abstract final class Motion {
  static const quick = Duration(milliseconds: 160);
  static const normal = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 460);
  static const curve = Curves.easeOutCubic;
  static const spring = Curves.easeOutBack;
}

/// Fades and slides [child] in when it first appears. Give neighbours a growing [index] and they
/// follow each other.
class Entrance extends StatefulWidget {
  const Entrance({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = const Offset(0, 22),
    this.scaleFrom = 1,
    this.enabled = true,
  });

  final Widget child;
  final int index;
  final Offset offset;
  final double scaleFrom;

  /// Only read once, when the widget appears.
  final bool enabled;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  static const _step = 38;
  late final int _wait = min(widget.index, 14) * _step;
  late final _c = AnimationController(
    vsync: this,
    duration: Motion.slow + Duration(milliseconds: _wait),
    value: widget.enabled && !lite ? 0 : 1,
  );
  late final _t = CurvedAnimation(
    parent: _c,
    curve: Interval(_wait / (_wait + Motion.slow.inMilliseconds), 1, curve: Motion.curve),
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _c.forward();
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => lite
      ? widget.child
      : FadeTransition(
          opacity: _t,
          child: AnimatedBuilder(
            animation: _t,
            child: widget.child,
            builder: (context, child) => Transform.translate(
              offset: widget.offset * (1 - _t.value),
              child: Transform.scale(scale: widget.scaleFrom + (1 - widget.scaleFrom) * _t.value, child: child),
            ),
          ),
        );
}

/// Shows and hides [builder]'s widget with a fade and a slide from [offset] (in its own sizes).
/// While hidden it isn't built at all.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.visible, required this.builder, this.offset = Offset.zero});
  final bool visible;
  final WidgetBuilder builder;
  final Offset offset;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: lite ? Duration.zero : Motion.normal,
    reverseDuration: lite ? Duration.zero : Motion.quick,
    value: 0,
  );
  late final _t = CurvedAnimation(parent: _c, curve: Motion.curve, reverseCurve: Curves.easeIn);
  late final _slide = Tween(begin: widget.offset, end: Offset.zero).animate(_t);

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s.isDismissed) setState(() {});
    });
    if (widget.visible) _c.forward();
  }

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (widget.visible != old.visible) widget.visible ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible && _c.isDismissed) return const SizedBox.shrink();
    return IgnorePointer(
      ignoring: !widget.visible,
      child: FadeTransition(
        opacity: _t,
        child: SlideTransition(position: _slide, child: widget.builder(context)),
      ),
    );
  }
}

/// Runs a controller round and round, and leaves it still when the device asks for less motion.
abstract class LoopState<T extends StatefulWidget> extends State<T> with SingleTickerProviderStateMixin {
  Duration get period;

  /// Whether it still moves on a television.
  bool get essential => false;
  late final loop = AnimationController(vsync: this, duration: period, value: 0.35);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || (lite && !essential)) {
      loop.stop();
    } else if (!loop.isAnimating) {
      loop.repeat();
    }
  }

  @override
  void dispose() {
    loop.dispose();
    super.dispose();
  }
}

/// Three small bars that dance like a sound meter: "this is live".
class LiveBars extends StatefulWidget {
  const LiveBars({super.key, this.size = 12, this.color = Tok.live});
  final double size;
  final Color color;

  @override
  State<LiveBars> createState() => _LiveBarsState();
}

class _LiveBarsState extends LoopState<LiveBars> {
  @override
  Duration get period => const Duration(milliseconds: 1300);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.square(widget.size), painter: _BarsPainter(loop, widget.color)),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 4.4;
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      // Whole numbers of waves per round, so the loop has no jump.
      final wave = 0.5 + 0.5 * sin(2 * pi * (t.value * (i == 1 ? 2 : 1) + i * 0.31));
      final h = size.height * (0.35 + 0.65 * wave);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * w * 1.7, size.height - h, w, h), Radius.circular(w / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color;
}

/// A band of light that sweeps over grey [Bone]s while something loads.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends LoopState<Shimmer> {
  @override
  Duration get period => const Duration(milliseconds: 1500);

  @override
  Widget build(BuildContext context) => lite
      ? widget.child
      : RepaintBoundary(
          child: AnimatedBuilder(
            animation: loop,
            child: widget.child,
            builder: (context, child) => ShaderMask(
              blendMode: BlendMode.srcATop,
              shaderCallback: (box) => LinearGradient(
                begin: Alignment(-2.4 + 4 * loop.value, -0.4),
                end: Alignment(-0.8 + 4 * loop.value, 0.4),
                colors: const [Color(0xFF9A9AA2), Colors.white, Color(0xFF9A9AA2)],
              ).createShader(box),
              child: child,
            ),
          ),
        );
}

class Bone extends StatelessWidget {
  const Bone({super.key, this.width, this.height, this.radius = Tok.radius});
  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: ShapeDecoration(color: Colors.white.withValues(alpha: 0.1), shape: Tok.shape(radius)),
  );
}

/// How far a programme is; fills up from the left when it appears.
class ProgressLine extends StatelessWidget {
  const ProgressLine(this.value, {super.key, this.height = 5});
  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: value),
    duration: const Duration(milliseconds: 900),
    curve: Motion.curve,
    builder: (context, v, _) => Container(
      height: height,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(height),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: v.clamp(0.0, 1.0),
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(color: Tok.accent, borderRadius: BorderRadius.circular(height)),
        ),
      ),
    ),
  );
}

/// A heart that jumps when it is filled.
class Heart extends StatelessWidget {
  const Heart({super.key, required this.filled, this.size = 20, this.color = Tok.live, this.showEmpty = true});
  final bool filled;
  final double size;
  final Color color;
  final bool showEmpty;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 420),
    reverseDuration: Motion.quick,
    switchInCurve: Curves.elasticOut,
    transitionBuilder: (child, t) => ScaleTransition(scale: t, child: child),
    child: filled
        ? Icon(CupertinoIcons.heart_fill, key: const ValueKey(true), size: size, color: color)
        : showEmpty
        ? Icon(CupertinoIcons.heart, key: const ValueKey(false), size: size, color: color)
        : SizedBox.square(key: const ValueKey(false), dimension: size),
  );
}

/// Rings that spread from [child] like a signal while a channel is being tuned.
class SignalRings extends StatefulWidget {
  const SignalRings({super.key, required this.size, required this.child, this.color = Colors.white});
  final double size;
  final Widget child;
  final Color color;

  @override
  State<SignalRings> createState() => _SignalRingsState();
}

class _SignalRingsState extends LoopState<SignalRings> {
  @override
  Duration get period => const Duration(milliseconds: 2100);

  @override
  bool get essential => true; // without it, tuning looks like hanging

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading',
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _RingsPainter(loop, widget.color),
        child: SizedBox.square(
          dimension: widget.size,
          child: Center(child: widget.child),
        ),
      ),
    ),
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 3; i++) {
      final at = (t.value + i / 3) % 1;
      final grown = Curves.easeOut.transform(at);
      canvas.drawCircle(
        size.center(Offset.zero),
        size.shortestSide * (0.24 + 0.26 * grown),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * (1 - at) + 0.5
          ..color = color.withValues(alpha: 0.75 * (1 - at) * min(1, at * 6)),
      );
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.color != color;
}

/// Grows the next page out of [from], the tile it was opened with.
class GrowRoute<T> extends PageRouteBuilder<T> {
  GrowRoute({required WidgetBuilder builder, required this.from})
    : super(
        transitionDuration: lite ? Duration.zero : const Duration(milliseconds: 360),
        reverseTransitionDuration: lite ? Duration.zero : const Duration(milliseconds: 260),
        pageBuilder: (context, _, _) => builder(context),
      );

  final Rect? from;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> a, Animation<double> _, Widget child) => lite
      ? child
      : LayoutBuilder(
          builder: (context, box) {
            final full = Offset.zero & box.biggest;
            final start =
                from ?? Rect.fromCenter(center: full.center, width: full.width * 0.7, height: full.height * 0.7);
            return AnimatedBuilder(
              animation: a,
              child: child,
              builder: (context, child) {
                // Always the same widgets, so the page keeps its state when the move ends.
                final t = Curves.easeInOutCubicEmphasized.transform(a.value);
                final rect = Rect.lerp(start, full, t)!;
                return Opacity(
                  opacity: (a.value * 5).clamp(0, 1),
                  child: ClipRRect(
                    clipper: _RectClip(rect, Tok.radius * (1 - t)),
                    clipBehavior: a.isCompleted ? Clip.none : Clip.antiAlias,
                    child: child,
                  ),
                );
              },
            );
          },
        );
}

class _RectClip extends CustomClipper<RRect> {
  const _RectClip(this.rect, this.radius);
  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool shouldReclip(_RectClip old) => old.rect != rect || old.radius != radius;
}

/// A page's name at the top of it.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Entrance(
    offset: const Offset(-18, 0),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Tok.text,
        fontSize: 30,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.9,
      ),
    ),
  );
}

/// An empty or failed page: a round icon, a line and what to do next.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.text, this.title, this.action});
  final IconData icon;
  final String? title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final low = isLow(context);
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, low ? 12 : 24, 24, (low ? 8 : 24) + MediaQuery.paddingOf(context).bottom),
        child: Entrance(
          scaleFrom: 0.94,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Glass(
                  radius: 42,
                  child: SizedBox.square(
                    dimension: low ? 52 : 84,
                    child: Icon(icon, size: low ? 24 : 36, color: Tok.text),
                  ),
                ),
                SizedBox(height: low ? 10 : 20),
                if (title != null) ...[
                  Text(
                    title!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Tok.text, fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Tok.muted, fontSize: 16, height: 1.45),
                ),
                if (action != null) ...[const SizedBox(height: 22), action!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A dialog that pops up from slightly below its size.
Future<T?> showPop<T>(BuildContext context, WidgetBuilder builder, {bool dismissible = true}) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: dismissible,
  barrierLabel: 'Close',
  barrierColor: Colors.black.withValues(alpha: 0.66),
  transitionDuration: Motion.normal,
  pageBuilder: (context, _, _) => SafeArea(child: builder(context)),
  transitionBuilder: (context, a, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
    child: ScaleTransition(
      scale: Tween(
        begin: 0.9,
        end: 1.0,
      ).animate(CurvedAnimation(parent: a, curve: Motion.spring, reverseCurve: Curves.easeIn)),
      child: child,
    ),
  ),
);
