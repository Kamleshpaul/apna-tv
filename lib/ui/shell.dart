import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import 'browse_page.dart';
import 'channel_widgets.dart';
import 'favourites_page.dart';
import 'glass.dart';
import 'home_page.dart';
import 'logo.dart';
import 'motion.dart';
import 'pressable.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'theme.dart';

const _labels = ['Home', 'Browse', 'Search', 'Favourites', 'Settings'];
const _icons = [CupertinoIcons.house, CupertinoIcons.square_grid_2x2, CupertinoIcons.search, CupertinoIcons.heart, CupertinoIcons.gear_alt];
const _selectedIcons = [CupertinoIcons.house_fill, CupertinoIcons.square_grid_2x2_fill, CupertinoIcons.search, CupertinoIcons.heart_fill, CupertinoIcons.gear_alt_fill];

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;
  final List<int> _built = [0];
  bool _resumeDone = false;
  bool _resumeScheduled = false;
  Source? _browseSource;
  int _browseRequest = 0;

  late final AppState _state;
  late final List<FocusNode> _menuNodes;
  late final List<FocusScopeNode> _pageScopes;

  /// Resume only applies to the setting as it was at startup; turning it on
  /// in Settings later must not suddenly open the player.
  late final bool _resumeAtStart;

  @override
  void initState() {
    super.initState();
    _state = AppScope.read(context);
    _resumeAtStart = _state.settings.resumeLast;
    _menuNodes = [for (var i = 0; i < 5; i++) FocusNode(debugLabel: 'menu:$i')];
    _pageScopes = [for (var i = 0; i < 5; i++) FocusScopeNode(debugLabel: 'page:$i')];
    _state.addListener(_maybeResume);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeResume());
  }

  @override
  void dispose() {
    _state.removeListener(_maybeResume);
    for (final n in _menuNodes) {
      n.dispose();
    }
    for (final n in _pageScopes) {
      n.dispose();
    }
    super.dispose();
  }

  void _maybeResume() {
    if (_resumeDone || _resumeScheduled || !mounted) return;
    if (!_resumeAtStart || !_state.settings.resumeLast) return;
    if (_state.recent.isEmpty) return;
    _resumeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeScheduled = false;
      if (!mounted || _resumeDone) return;
      if (!_state.settings.resumeLast) return;
      final recent = _state.recent;
      if (recent.isEmpty) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        // A player (or dialog) is already open; do not resume over it.
        _resumeDone = true;
        return;
      }
      _resumeDone = true;
      _state.removeListener(_maybeResume);
      openPlayer(context, recent.first, _state.channels);
    });
  }

  bool get _isTv => _state.isTv;

  void _goToIndex(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      if (!_built.contains(i)) _built.add(i);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreFocusIfNeeded(i));
  }

  void _seeAll(Source source) {
    setState(() {
      _browseSource = source;
      _browseRequest++;
      _index = 1;
      if (!_built.contains(1)) _built.add(1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreFocusIfNeeded(1));
  }

  bool _focusIsLost() {
    if (!_isTv) return false;
    final pf = FocusManager.instance.primaryFocus;
    if (pf == null || pf is FocusScopeNode || pf.context == null) return true;
    if (!pf.canRequestFocus) return true;
    // Focused node inside a subtree that just became unfocusable (hidden
    // page): it can still be primary until the unfocus lands a frame later.
    return pf.ancestors.any((a) => !a.descendantsAreFocusable);
  }

  void _restoreFocusIfNeeded(int i) {
    if (!mounted || !_focusIsLost()) return;
    _focusFirstIn(i);
  }

  /// Focuses the item at the top left of a page.
  void _focusFirstIn(int i, {bool fields = false}) {
    final nodes = [
      for (final node in _pageScopes[i].traversalDescendants)
        if (node.context case final at? when fields || !_isTv || !_insideTextField(at)) node,
    ];
    if (nodes.isEmpty) return;
    nodes
        .reduce((a, b) {
          final down = b.rect.top - a.rect.top;
          return down < -2 || (down < 2 && b.rect.left < a.rect.left) ? b : a;
        })
        .requestFocus();
  }

  static bool _insideTextField(BuildContext context) {
    var inside = false;
    context.visitAncestorElements((element) {
      final w = element.widget;
      if (w is TextField || w is EditableText) {
        inside = true;
        return false;
      }
      return true;
    });
    // The node itself may be the EditableText's element.
    final w = context.widget;
    if (w is EditableText || w is TextField) inside = true;
    return inside;
  }

  KeyEventResult _onContentKey(FocusNode node, KeyEvent event) {
    if (!_isTv) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == node || primary.context == null) {
      return KeyEventResult.ignored;
    }
    if (_menuNodes.contains(primary)) return KeyEventResult.ignored;
    final scope = _pageScopes[_index];
    final focused = primary.rect;
    if (focused.isEmpty) return KeyEventResult.ignored;
    // If another focusable item in this page is above this one, let normal directional focus move to it.
    for (final candidate in scope.traversalDescendants) {
      if (candidate == primary || candidate.context == null) continue;
      final r = candidate.rect;
      if (r.isEmpty) continue;
      if (r.bottom <= focused.top + 2) {
        return KeyEventResult.ignored;
      }
    }
    _menuNodes[_index].requestFocus();
    return KeyEventResult.handled;
  }

  Widget _page(int i) {
    final Widget page = switch (i) {
      0 => HomePage(onSeeAll: _seeAll, active: _index == 0),
      1 => BrowsePage(initialSource: _browseSource, sourceRequest: _browseRequest),
      2 => const SearchPage(),
      3 => const FavouritesPage(),
      _ => const SettingsPage(),
    };
    final hidden = i != _index;
    return FocusScope(
      node: _pageScopes[i],
      autofocus: false,
      // The scope node itself covers the whole page; as a directional
      // candidate it would shadow the real items inside the page.
      skipTraversal: true,
      child: TickerMode(
        enabled: !hidden,
        child: ExcludeFocus(
          excluding: hidden,
          child: Offstage(
            offstage: hidden,
            child: _PageMove(active: !hidden, child: page),
          ),
        ),
      ),
    );
  }

  Widget _content() {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _onContentKey,
      child: Stack(children: [for (final i in _built) Positioned.fill(child: _page(i))]),
    );
  }

  /// Down goes back to where the page was left, Left and Right stay in the menu.
  KeyEventResult _onMenuKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final at = _menuNodes.indexWhere((n) => n.hasPrimaryFocus);
    if (at < 0) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowRight:
        final next = at + (event.logicalKey == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        if (next >= 0 && next < _menuNodes.length) _menuNodes[next].requestFocus();
      case LogicalKeyboardKey.arrowDown:
        final last = _pageScopes[_index].focusedChild;
        if (last != null && last is! FocusScopeNode && last.context != null && last.canRequestFocus) {
          last.requestFocus();
        } else {
          _focusFirstIn(_index, fields: true);
        }
      case LogicalKeyboardKey.arrowUp:
        break;
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// The television's menu: a bar of glass along the top.
  Widget _menu() {
    const width = 126.0, height = 46.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(Tok.gutter(true), 20, Tok.gutter(true), 6),
      child: Row(
        children: [
          const LogoMark(size: 46),
          const SizedBox(width: 22),
          Focus(
            canRequestFocus: false,
            onKeyEvent: _onMenuKey,
            child: Glass(
              radius: 28,
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: SizedBox(
                  width: width * 5,
                  height: height,
                  child: Stack(
                    children: [
                      // One highlight for all items, so it travels from page to page.
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 380),
                        curve: Curves.easeOutBack,
                        left: _index * width,
                        width: width,
                        height: height,
                        child: DecoratedBox(
                          decoration: BoxDecoration(gradient: Tok.fill, borderRadius: BorderRadius.circular(23)),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < 5; i++)
                            SizedBox(
                              width: width,
                              height: height,
                              child: Pressable(
                                focusNode: _menuNodes[i],
                                label: _labels[i],
                                selected: i == _index,
                                scale: 1,
                                radius: 23,
                                glow: false,
                                onTap: () => _goToIndex(i),
                                builder: (context, focused) => _menuEntry(i, focused),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuEntry(int i, bool focused) {
    final selected = i == _index;
    final color = selected ? Tok.onFill : Tok.text;
    return AnimatedContainer(
      duration: Motion.quick,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: focused && !selected ? 0.2 : 0),
        borderRadius: BorderRadius.circular(23),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(selected ? _selectedIcons[i] : _icons[i], size: 19, color: color),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              _labels[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = AppScope.of(context).isTv;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _index != 0) _goToIndex(0);
      },
      child: Scaffold(
        backgroundColor: Tok.bg,
        extendBody: true, // lists scroll on under the floating bar
        body: Stack(
          children: [
            const Positioned.fill(child: _AmbientGlow()),
            if (isTv)
              Column(
                children: [
                  _menu(),
                  Expanded(child: _content()),
                ],
              )
            else
              SafeArea(bottom: false, child: _content()),
          ],
        ),
        bottomNavigationBar: isTv ? null : PhoneNav(selectedIndex: _index, onSelected: _goToIndex),
      ),
    );
  }
}

/// A soft light at the top of the page in the colour of the channel being looked at.
class _AmbientGlow extends StatelessWidget {
  const _AmbientGlow();

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ValueListenableBuilder<Color>(
      valueListenable: ambient,
      builder: (context, color, _) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        builder: (context, color, _) => CustomPaint(painter: _GlowPainter(color!), size: Size.infinite),
      ),
    ),
  );
}

/// Two lights, so that the glass above them has something to play with.
class _GlowPainter extends CustomPainter {
  const _GlowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final hsl = HSLColor.fromColor(color);
    void light(Offset at, double reach, Color c, double alpha) {
      final circle = Rect.fromCircle(center: Offset(size.width * at.dx, size.height * at.dy), radius: reach);
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              c.withValues(alpha: alpha),
              c.withValues(alpha: alpha * 0.35),
              c.withValues(alpha: 0),
            ],
            stops: const [0, 0.5, 1],
          ).createShader(circle),
      );
    }

    final reach = size.longestSide * 0.62;
    light(const Offset(0.8, 0.06), reach, color, 0.75);
    light(const Offset(0.02, 0.2), reach * 0.75, hsl.withHue((hsl.hue + 48) % 360).toColor(), 0.42);
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.color != color;
}

/// Lets a page rise into place each time it is opened, and keeps its state in between.
class _PageMove extends StatefulWidget {
  const _PageMove({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_PageMove> createState() => _PageMoveState();
}

class _PageMoveState extends State<_PageMove> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.normal);
  late final _t = CurvedAnimation(parent: _c, curve: Motion.curve);
  late final _slide = Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(_t);

  @override
  void initState() {
    super.initState();
    _c.forward();
  }

  @override
  void didUpdateWidget(_PageMove old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _t,
    child: SlideTransition(position: _slide, child: widget.child),
  );
}

/// The phone's floating bar. The highlight slides to the page that is opened.
class PhoneNav extends StatelessWidget {
  const PhoneNav({super.key, required this.selectedIndex, required this.onSelected});
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  Widget _item(BuildContext context, int i) {
    final selected = i == selectedIndex;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkResponse(
          onTap: () => onSelected(i),
          highlightColor: Colors.transparent,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: selected ? 1.12 : 1,
                duration: Motion.normal,
                curve: Motion.spring,
                child: Icon(selected ? _selectedIcons[i] : _icons[i], size: 23, color: selected ? Tok.text : Colors.white.withValues(alpha: 0.75)),
              ),
              const SizedBox(height: 4),
              AnimatedDefaultTextStyle(
                duration: Motion.quick,
                style: Theme.of(context).textTheme.labelSmall!.copyWith(
                  fontSize: 11,
                  letterSpacing: 0,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Tok.text : Colors.white.withValues(alpha: 0.75),
                ),
                child: Text(_labels[i], maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Tok.bg.withValues(alpha: 0), Tok.bg.withValues(alpha: 0.8)],
      ),
    ),
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Glass(
              radius: 33,
              blur: true,
              shade: 0.6,
              child: SizedBox(
                height: 66,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Stack(
                      children: [
                        AnimatedAlign(
                          duration: const Duration(milliseconds: 380),
                          curve: Curves.easeOutBack,
                          alignment: Alignment(-1 + selectedIndex * 0.5, 0),
                          child: FractionallySizedBox(
                            widthFactor: 0.2,
                            child: Container(
                              height: 54,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(27),
                              ),
                            ),
                          ),
                        ),
                        Row(children: [for (var i = 0; i < 5; i++) _item(context, i)]),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
