import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../services/browser_player.dart';
import '../services/tv_player.dart' show onDesktop;
import '../services/updater.dart';
import '../theme/theme.dart';
import '../widgets/channel_card.dart';
import '../widgets/dialog_buttons.dart';
import '../widgets/glass.dart';
import '../widgets/logo.dart';
import '../widgets/motion.dart';
import '../widgets/number_entry.dart';
import '../widgets/page_scroll.dart';
import '../widgets/pressable.dart';
import '../widgets/update_dialog.dart';
import '../widgets/wallpaper.dart';
import 'browse_screen.dart';
import 'favourites_screen.dart';
import 'guide_screen.dart';
import 'home_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

const _labels = ['Home', 'Browse', 'Search', 'Favourites', 'Settings'];
const _icons = [
  CupertinoIcons.house_fill,
  CupertinoIcons.square_grid_2x2_fill,
  CupertinoIcons.search,
  CupertinoIcons.heart_fill,
  CupertinoIcons.gear_alt_fill,
];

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
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _lookForUpdate();
        _state.checkReminders();
      },
    );
    _state.due.addListener(_remind);
    _state.onSleep = _sleep;
    WidgetsBinding.instance.addPostFrameCallback((_) => _remind());
    if (_state.updater != null)
      _updateTimer = Timer.periodic(const Duration(minutes: 15), (_) => _lookForUpdate(always: true));
    _lookForUpdate();
  }

  @override
  void dispose() {
    _state.due.removeListener(_remind);
    _state.onSleep = null;
    _updateTimer?.cancel();
    _lifecycle.dispose();
    _scrolled.dispose();
    _state.removeListener(_maybeResume);
    for (final n in _menuNodes) {
      n.dispose();
    }
    for (final n in _pageScopes) {
      n.dispose();
    }
    super.dispose();
  }

  /// Tells the user that a show starts, whatever is on the screen.
  Future<void> _remind() async {
    final reminder = _state.due.value;
    if (reminder == null || !mounted) return;
    final channel = _state.byId(reminder.channelId);
    // Right after the start the channels are still being loaded.
    if (channel == null && _state.loading) {
      Timer(const Duration(seconds: 2), _remind);
      return;
    }
    _state.due.value = null;
    if (channel == null) return;
    final watch = await showPop<bool>(
      context,
      (context) => AlertDialog(
        title: Text(reminder.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: dialogWidth(context),
          child: Text(
            'Starts now on ${channel.name}.',
            style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4),
          ),
        ),
        actions: [
          DialogButtons([
            PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop(false)),
            PillButton(
              label: 'Watch now',
              primary: true,
              autofocus: true,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ]),
        ],
      ),
    );
    if (watch != true || !mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(openPlayer(context, channel, _state.channels));
  }

  /// The sleep timer has run out: the player goes, and with it what kept the screen on.
  void _sleep() {
    if (!mounted) return;
    if (onDesktop) unawaited(BrowserPlayer.close());
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (!onDesktop) unawaited(SystemNavigator.pop());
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

  AppUpdate? _update;
  DateTime? _askedAt;
  Timer? _updateTimer;
  late final AppLifecycleListener _lifecycle;

  /// The version last offered. After Cancel it isn't offered again until the app is started anew.
  String? _offered;
  bool _offering = false;

  /// Looks for a new release at start, on coming back to the app and every quarter of an hour.
  Future<void> _lookForUpdate({bool always = false}) async {
    final updater = _state.updater, asked = _askedAt;
    if (updater == null || _offering) return;
    if (!always && asked != null && DateTime.now().difference(asked) < const Duration(minutes: 5)) return;
    _askedAt = DateTime.now();
    try {
      final update = await updater.check();
      _update = update?.version == _offered ? null : update;
    } catch (e) {
      debugPrint('Update check: $e'); // next time
    }
    _offerUpdate();
  }

  /// Never over a channel being watched; it waits until the user is back here.
  void _offerUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final update = _update;
      if (!mounted || update == null || _offering || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      _update = null;
      _offered = update.version;
      _offering = true;
      await showUpdateDialog(context, _state.updater!, update);
      _offering = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate(); // nothing may be moving when the timer finds one
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.isCurrentOf(context); // comes here again when the player closes
    if (_update != null) _offerUpdate();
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
    nodes.reduce((a, b) {
      final down = b.rect.top - a.rect.top;
      return down < -2 || (down < 2 && b.rect.left < a.rect.left) ? b : a;
    }).requestFocus();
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
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.guide) {
      unawaited(openGuide(context));
      return KeyEventResult.handled;
    }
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

  /// Whether Home has been scrolled away from its top.
  final _scrolled = ValueNotifier(false);

  Widget _page(int i) {
    Widget page = switch (i) {
      0 => HomeScreen(onSeeAll: _seeAll, active: _index == 0),
      1 => BrowseScreen(initialSource: _browseSource, sourceRequest: _browseRequest),
      2 => const SearchScreen(),
      3 => const FavouritesScreen(),
      _ => const SettingsScreen(),
    };
    // Home's picture runs up to the edge of the screen; the others stay clear of it.
    if (i == 0) {
      page = SafeArea(top: false, bottom: false, child: page);
    } else {
      page = _isTv
          ? Padding(
              padding: const EdgeInsets.only(top: tvMenuHeight),
              child: page,
            )
          : SafeArea(bottom: false, child: page);
    }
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
              radius: Tok.capsule,
              shade: 0.5,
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
                        child: const DecoratedBox(
                          decoration: ShapeDecoration(color: Tok.fill, shape: StadiumBorder()),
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
                                radius: Tok.capsule,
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
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: focused && !selected ? 0.2 : 0),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(_icons[i], size: 19, color: color),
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
    return NumberEntry(
      child: PopScope(
        canPop: _index == 0,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && _index != 0) _goToIndex(0);
        },
        child: Scaffold(
          backgroundColor: Tok.bg,
          extendBody: true, // lists scroll on under the floating bar
          body: Stack(
            children: [
              const Positioned.fill(child: Wallpaper()),
              Positioned.fill(
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) {
                    if (_index == 0 && n.depth == 0 && n.metrics.axis == Axis.vertical) {
                      _scrolled.value = n.metrics.pixels > 24;
                    }
                    return false;
                  },
                  child: _content(),
                ),
              ),
              if (isTv)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: tvMenuHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Home's picture shows behind the menu; what scrolls up goes behind the wallpaper.
                      ValueListenableBuilder(
                        valueListenable: _scrolled,
                        builder: (context, scrolled, child) => AnimatedOpacity(
                          opacity: scrolled ? 1 : 0,
                          duration: lite ? Duration.zero : Motion.quick,
                          child: child,
                        ),
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            maxHeight: MediaQuery.sizeOf(context).height,
                            minHeight: MediaQuery.sizeOf(context).height,
                            child: const Wallpaper(),
                          ),
                        ),
                      ),
                      _menu(),
                    ],
                  ),
                ),
            ],
          ),
          bottomNavigationBar: isTv ? null : PhoneNav(selectedIndex: _index, onSelected: _goToIndex),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) => lite
      ? widget.child
      : FadeTransition(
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
    final low = isLow(context);
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkResponse(
          onTap: () => onSelected(i),
          highlightColor: Colors.transparent,
          child: Center(
            child: Flex(
              direction: low ? Axis.horizontal : Axis.vertical,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: selected ? 1.12 : 1,
                  duration: Motion.normal,
                  curve: Motion.spring,
                  child: Icon(_icons[i], size: 23, color: selected ? Tok.text : Colors.white.withValues(alpha: 0.75)),
                ),
                SizedBox(height: 4, width: low ? 7 : 0),
                Flexible(
                  child: AnimatedDefaultTextStyle(
                    duration: Motion.quick,
                    style: Theme.of(context).textTheme.labelSmall!.copyWith(
                      fontSize: 11,
                      letterSpacing: 0,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Tok.text : Colors.white.withValues(alpha: 0.75),
                    ),
                    child: Text(_labels[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isLow(context) ? 620 : 520),
          child: Glass(
            blur: true,
            radius: Tok.capsule,
            shade: 0.25,
            child: SizedBox(
              height: isLow(context) ? 50 : 66,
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
                            height: isLow(context) ? 40 : 54,
                            decoration: ShapeDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              shape: const StadiumBorder(),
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
  );
}
