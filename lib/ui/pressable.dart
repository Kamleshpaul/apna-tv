import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'theme.dart';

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
      if (!_held && down != null && widget.onLongPress != null &&
          DateTime.now().difference(down) > const Duration(milliseconds: 450)) {
        _held = true;
        widget.onLongPress!();
      }
    } else if (e is KeyUpEvent) {
      final tap = _downAt != null && !_held;
      _downAt = null;
      _press(false);
      if (tap) widget.onTap();
    }
    return KeyEventResult.handled;
  }

  void _press(bool down) {
    if (mounted && _down != down) setState(() => _down = down);
  }

  void _onFocus(bool has) {
    setState(() {
      _focused = has;
      if (!has) _down = false;
    });
    _downAt = null;
    if (!has) return;
    widget.onFocus?.call();
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Motion.curve);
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
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          onLongPress: widget.onLongPress,
          child: AnimatedScale(
            scale: (show ? widget.scale : 1) * (_down ? 0.95 : 1),
            duration: _down ? const Duration(milliseconds: 80) : Motion.normal,
            curve: _down ? Curves.easeOut : Motion.spring,
            child: AnimatedContainer(
              duration: Motion.quick,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                boxShadow: [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: show && widget.glow ? 0.3 : 0),
                    blurRadius: 26,
                    spreadRadius: 1,
                  ),
                ],
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                border: Border.all(color: Colors.white.withValues(alpha: show ? 1 : 0), width: 2.5),
              ),
              child: widget.builder(context, show),
            ),
          ),
        ),
      ),
    );
  }
}

/// A pill button built on [Pressable]. [primary] fills it with the accent colour.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.primary = false,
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
  final bool? selected;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final filled = primary || selected == true;
    final fg = filled ? Tok.onFill : Tok.text;
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      autofocus: autofocus,
      radius: 24,
      selected: selected,
      builder: (context, focused) => AnimatedContainer(
        duration: Motion.normal,
        curve: Motion.curve,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          // Both as gradients, so that one fades into the other.
          gradient: filled
              ? Tok.fill
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: focused ? 0.4 : 0.26),
                    Colors.white.withValues(alpha: focused ? 0.24 : 0.09),
                  ],
                ),
          border: Border.all(color: Colors.white.withValues(alpha: filled ? 0 : 0.24)),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null || icon != null) ...[
              if (leading != null)
                leading!(fg)
              else
                AnimatedSwitcher(
                  duration: Motion.normal,
                  transitionBuilder: (child, t) => ScaleTransition(scale: t, child: child),
                  child: Icon(icon, key: ValueKey(icon), size: 20, color: fg),
                ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}
