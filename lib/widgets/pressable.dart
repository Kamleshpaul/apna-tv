import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/theme.dart';
import 'glass.dart';
import 'motion.dart';

/// The one tappable building block: touch on phones, D-pad focus and OK on televisions.
/// Holding OK (or a long touch) runs [onLongPress].
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    required this.onTap,
    this.onLongPress,
    this.onFocus,
    this.focusNode,
    this.autofocus = false,
    this.scale = 1.05,
    this.radius = Tok.radius,
    this.glow = true,
    this.frame = true,
    this.label,
    this.selected,
  });

  /// [focused] is true only while the remote's focus is on this item.
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onFocus;
  final FocusNode? focusNode;
  final bool autofocus;
  final double scale;
  final double radius;

  /// Light around the item while it has focus.
  final bool glow;

  /// White line around the item while it has focus; without it [builder] has to show the focus.
  final bool frame;

  /// Replaces the child's own text for screen readers.
  final String? label;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _focused = false;
  DateTime? _downAt;
  bool _held = false;
  bool _down = false;
  bool _clicking = false;

  static final _ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  // Acts on key up, so a page opened by OK never receives the same key press.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_ok.contains(e.logicalKey)) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _downAt = DateTime.now();
      _held = false;
      _press(true);
    } else if (e is KeyRepeatEvent) {
      final down = _downAt;
      if (!_held &&
          down != null &&
          widget.onLongPress != null &&
          DateTime.now().difference(down) > const Duration(milliseconds: 450)) {
        _held = true;
        widget.onLongPress!();
      }
    } else if (e is KeyUpEvent) {
      final down = _downAt;
      _downAt = null;
      _press(false);
      if (down == null || _held) return KeyEventResult.handled;
      // Not every remote repeats a key that is held.
      final long = DateTime.now().difference(down) > const Duration(milliseconds: 600);
      long && widget.onLongPress != null ? widget.onLongPress!() : widget.onTap();
    }
    return KeyEventResult.handled;
  }

  void _press(bool down) {
    if (mounted && _down != down) setState(() => _down = down);
  }

  /// A click takes the focus along, or the line around the last item would stay behind.
  void _click(BuildContext inside) {
    final node = Focus.of(inside);
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional && !node.hasPrimaryFocus) {
      _clicking = true;
      node.requestFocus();
    }
    widget.onTap();
  }

  void _onFocus(bool has) {
    final clicked = _clicking;
    _clicking = false;
    setState(() {
      _focused = has;
      if (!has) _down = false;
    });
    _downAt = null;
    if (!has) return;
    widget.onFocus?.call();
    if (!clicked && FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: Duration(milliseconds: lite ? 120 : 220),
        curve: Motion.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final show = _focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return Semantics(
      button: true,
      label: widget.label,
      selected: widget.selected,
      excludeSemantics: widget.label != null,
      onTap: widget.onTap,
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onKeyEvent: _onKey,
        onFocusChange: _onFocus,
        child: Builder(
          builder: (inside) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _click(inside),
            onTapDown: (_) => _press(true),
            onTapUp: (_) => _press(false),
            onTapCancel: () => _press(false),
            onLongPress: widget.onLongPress,
            child: AnimatedScale(
              scale: (show ? widget.scale : 1) * (_down ? 0.95 : 1),
              duration: _down ? const Duration(milliseconds: 80) : (lite ? Motion.quick : Motion.normal),
              curve: _down || lite ? Curves.easeOut : Motion.spring,
              child: AnimatedContainer(
                duration: Motion.quick,
                decoration: ShapeDecoration(
                  shape: Tok.shape(widget.radius),
                  shadows: [
                    if (!lite)
                      BoxShadow(
                        color: Colors.white.withValues(alpha: show && widget.glow ? 0.3 : 0),
                        blurRadius: 26,
                        spreadRadius: 1,
                      ),
                  ],
                ),
                foregroundDecoration: ShapeDecoration(
                  shape: Tok.shape(
                    widget.radius,
                    side: BorderSide(color: Colors.white.withValues(alpha: show && widget.frame ? 1 : 0), width: 2.5),
                  ),
                ),
                child: widget.builder(context, show),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A capsule of glass, or a white one when it is [primary] or [selected].
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.primary = false,
    this.round = false,
    this.small = false,
    this.selected,
    this.focusNode,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// Takes the place of [icon]; gets the text's colour.
  final Widget Function(Color color)? leading;
  final bool primary;

  /// Only the icon, in a circle. It opens up to show [label] while the remote is on it.
  final bool round;

  /// A little lower, for a row beside other things.
  final bool small;
  final bool? selected;
  final FocusNode? focusNode;
  final bool autofocus;

  static const _text = TextStyle(fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: -0.2);

  /// The width [label] needs, at the user's text size.
  double widthOf(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: DefaultTextStyle.of(context).style.merge(_text)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width + 34 + (icon != null || leading != null ? 28 : 0);
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final filled = primary || selected == true;
    final fg = filled ? Tok.onFill : Tok.text;
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      autofocus: autofocus,
      radius: Tok.capsule,
      selected: selected,
      label: round ? label : null,
      builder: (context, focused) {
        final open = !round || focused;
        return Glass(
          radius: Tok.capsule,
          light: filled ? 1 : (focused ? 0.28 : 0.13),
          child: AnimatedSize(
            duration: Motion.normal,
            curve: Motion.curve,
            alignment: Alignment.centerLeft,
            child: Container(
              constraints: BoxConstraints(minHeight: small ? 38 : 48, minWidth: small ? 38 : 48),
              padding: small
                  ? EdgeInsets.symmetric(horizontal: open ? 13 : 10, vertical: 6)
                  : EdgeInsets.symmetric(horizontal: open ? 16 : 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center, // when it is stretched
                children: [
                  if (leading != null)
                    leading!(fg)
                  else if (icon != null)
                    AnimatedSwitcher(
                      duration: Motion.normal,
                      transitionBuilder: (child, t) => ScaleTransition(scale: t, child: child),
                      child: Icon(icon, key: ValueKey(icon), size: small ? 18 : 20, color: fg),
                    ),
                  if (open) ...[
                    if (leading != null || icon != null) const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text.copyWith(color: fg),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
