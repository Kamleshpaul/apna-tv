import 'dart:async';

import 'package:flutter/widgets.dart';

/// Watches how fast the lists below it move. Pictures of cards that only fly past are not worth
/// loading: a thousand of them at once keep the visible ones waiting and fill the memory.
class ScrollPace extends StatefulWidget {
  const ScrollPace({super.key, required this.child});
  final Widget child;

  /// True from the moment a list moves fast until shortly after it has slowed down.
  static final fast = ValueNotifier(false);

  @override
  State<ScrollPace> createState() => _ScrollPaceState();
}

class _ScrollPaceState extends State<ScrollPace> {
  static const _window = Duration(milliseconds: 200);
  final _clock = Stopwatch()..start();
  final _moves = <(Duration, double)>[];
  Timer? _rest;

  bool _onScroll(ScrollUpdateNotification n) {
    final now = _clock.elapsed;
    _moves
      ..removeWhere((m) => now - m.$1 > _window)
      ..add((now, (n.scrollDelta ?? 0).abs()));
    // Most of a page in a fifth of a second. A step of the remote or the mouse wheel is less.
    if (_moves.fold(0.0, (sum, m) => sum + m.$2) > n.metrics.viewportDimension * 0.8) {
      ScrollPace.fast.value = true;
      _rest?.cancel();
      _rest = Timer(const Duration(milliseconds: 120), _slow);
    }
    return false;
  }

  void _slow() => ScrollPace.fast.value = false;

  @override
  void dispose() {
    _rest?.cancel();
    _slow();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollUpdateNotification>(onNotification: _onScroll, child: widget.child);
}

/// For what loads something: [ready] turns true once, as soon as the list around it isn't moving fast.
mixin WaitsForSlow<T extends StatefulWidget> on State<T> {
  bool ready = !ScrollPace.fast.value;

  /// Called when [ready] turns true after the first build.
  void onReady() {}

  @override
  void initState() {
    super.initState();
    if (!ready) ScrollPace.fast.addListener(_check);
  }

  void _check() {
    if (ScrollPace.fast.value) return;
    ScrollPace.fast.removeListener(_check);
    setState(() => ready = true);
    onReady();
  }

  @override
  void dispose() {
    ScrollPace.fast.removeListener(_check);
    super.dispose();
  }
}

/// Shows [waiting] instead of [child] while the list around it moves fast.
class WhenSlow extends StatefulWidget {
  const WhenSlow({super.key, required this.waiting, required this.child});
  final Widget waiting;
  final Widget child;

  @override
  State<WhenSlow> createState() => _WhenSlowState();
}

class _WhenSlowState extends State<WhenSlow> with WaitsForSlow {
  @override
  Widget build(BuildContext context) => ready ? widget.child : widget.waiting;
}
