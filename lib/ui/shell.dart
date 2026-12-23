import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import 'browse_page.dart';
import 'channel_widgets.dart';
import 'favourites_page.dart';
import 'home_page.dart';
import 'logo.dart';
import 'motion.dart';
import 'pressable.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'theme.dart';

const _labels = ['Home', 'Browse', 'Search', 'Favourites', 'Settings'];
const _icons = [Icons.home_outlined, Icons.grid_view, Icons.search, Icons.favorite_border, Icons.settings_outlined];
const _selectedIcons = [Icons.home, Icons.grid_view_rounded, Icons.search, Icons.favorite, Icons.settings];

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;
  final List<int> _built = [0];
  bool _railExpanded = false;
  bool _resumeDone = false;
  bool _resumeScheduled = false;
  Source? _browseSource;
  int _browseRequest = 0;

  late final AppState _state;
  late final List<FocusNode> _railNodes;
  late final List<FocusScopeNode> _pageScopes;

  /// Resume only applies to the setting as it was at startup; turning it on
  /// in Settings later must not suddenly open the player.
  late final bool _resumeAtStart;

  @override
  void initState() {
    super.initState();
    _state = AppScope.read(context);
    _resumeAtStart = _state.settings.resumeLast;
    _railNodes = [for (var i = 0; i < 5; i++) FocusNode(debugLabel: 'rail:$i')];
    _pageScopes = [for (var i = 0; i < 5; i++) FocusScopeNode(debugLabel: 'page:$i')];
    _state.addListener(_maybeResume);
    FocusManager.instance.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeResume());
  }

  @override
  void dispose() {
    _state.removeListener(_maybeResume);
    FocusManager.instance.removeListener(_onFocusChanged);
    for (final n in _railNodes) {
      n.dispose();
    }
    for (final n in _pageScopes) {
      n.dispose();
    }
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final pf = FocusManager.instance.primaryFocus;
    final expanded = pf != null && _railNodes.contains(pf);
    if (expanded != _railExpanded) setState(() => _railExpanded = expanded);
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

  void _focusFirstIn(int i) {
    for (final node in _pageScopes[i].traversalDescendants) {
      if (node.context == null) continue;
      if (_isTv && _insideTextField(node.context!)) continue;
      node.requestFocus();
      return;
    }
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
    if (event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == node || primary.context == null) {
      return KeyEventResult.ignored;
    }
    if (_railNodes.contains(primary)) return KeyEventResult.ignored;
    if (_insideTextField(primary.context!)) return KeyEventResult.ignored;
    final scope = _pageScopes[_index];
    final focused = primary.rect;
    if (focused.isEmpty) return KeyEventResult.ignored;
    // If another focusable item in this page sits to the left (overlapping
    // vertically), let normal directional focus move to it.
    for (final candidate in scope.traversalDescendants) {
      if (candidate == primary || candidate.context == null) continue;
      final r = candidate.rect;
      if (r.isEmpty) continue;
      if (r.right <= focused.left + 2 && r.top < focused.bottom && r.bottom > focused.top) {
        return KeyEventResult.ignored;
      }
    }
    _railNodes[_index].requestFocus();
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

  static const _railItem = 60.0;
  static const _railGap = 8.0;

  Widget _rail() {
    return AnimatedContainer(
      duration: Motion.normal,
      curve: Motion.curve,
      width: _railExpanded ? 224 : 84,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Tok.surface,
            Tok.surface.withValues(alpha: _railExpanded ? 0.9 : 0.55),
          ],
        ),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.only(left: 19),
              child: Row(
                children: [
                  const LogoMark(size: 46),
                  if (_railExpanded)
                    const Flexible(
                      child: Padding(
                        padding: EdgeInsets.only(left: 14, top: 4),
                        child: Entrance(offset: Offset(-14, 0), child: Wordmark(width: 92)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Stack(
                children: [
                  // One highlight for all items, so it travels from page to page.
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 380),
                    curve: Curves.easeOutBack,
                    left: 0,
                    right: 0,
                    top: _index * (_railItem + _railGap),
                    height: _railItem,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: Tok.accentFill,
                        borderRadius: BorderRadius.circular(Tok.radius),
                      ),
                    ),
                  ),
                  Column(
                    children: [
                      for (var i = 0; i < 5; i++)
                        Padding(
                          padding: EdgeInsets.only(bottom: i == 4 ? 0 : _railGap),
                          child: Pressable(
                            focusNode: _railNodes[i],
                            label: _labels[i],
                            selected: i == _index,
                            scale: 1.0,
                            onTap: () => _goToIndex(i),
                            onFocus: () {
                              if (!_railExpanded) setState(() => _railExpanded = true);
                            },
                            builder: (context, focused) => _railEntry(i, focused),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _railEntry(int i, bool focused) {
    final selected = i == _index;
    final color = selected ? Tok.onAccent : (focused ? Tok.text : Tok.muted);
    return AnimatedContainer(
      duration: Motion.quick,
      height: _railItem,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: focused && !selected ? 0.1 : 0),
        borderRadius: BorderRadius.circular(Tok.radius),
      ),
      child: Row(
        children: [
          SizedBox(width: 64, child: Icon(selected ? _selectedIcons[i] : _icons[i], size: 26, color: color)),
          if (_railExpanded)
            Expanded(
              child: Entrance(
                offset: const Offset(-10, 0),
                child: Text(
                  _labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 17, fontWeight: FontWeight.w600),
                ),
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
              Row(
                children: [
                  _rail(),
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
        builder: (context, color, _) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.5, -1.1),
              radius: 1.25,
              colors: [color!.withValues(alpha: 0.6), color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    ),
  );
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
                child: Icon(
                  selected ? _selectedIcons[i] : _icons[i],
                  size: 23,
                  color: selected ? Tok.accent : Tok.muted,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedDefaultTextStyle(
                duration: Motion.quick,
                style: Theme.of(context).textTheme.labelSmall!.copyWith(
                  fontSize: 11,
                  letterSpacing: 0,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Tok.accent : Tok.muted,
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
        colors: [Tok.bg.withValues(alpha: 0), Tok.bg],
      ),
    ),
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Center(
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 520),
            height: 66,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF1A2026),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
              boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 24, offset: Offset(0, 8))],
            ),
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
                          color: Tok.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(18),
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
  );
}
