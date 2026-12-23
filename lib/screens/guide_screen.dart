import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../services/tv_player.dart' show onDesktop;
import '../theme/theme.dart';
import '../widgets/channel_card.dart';
import '../widgets/motion.dart';
import '../widgets/show_picture.dart';

Future<void> openGuide(BuildContext context) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    transitionDuration: lite ? Duration.zero : Motion.normal,
    pageBuilder: (_, _, _) => const GuideScreen(),
    transitionsBuilder: (_, a, _, child) => lite ? child : FadeTransition(opacity: a, child: child),
  ),
);

/// What is on, on every channel that has a schedule: channels down, time across.
///
/// The whole table is one item for the remote. It remembers which show is marked, so that moving
/// about costs little and never ends up somewhere else.
class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key});
  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  static const _half = 30 * 60000;
  static const _day = 24 * 60 * 60000;
  static const _height = 62.0;

  final _focus = FocusNode(debugLabel: 'guide');
  final _scroll = ScrollController();
  Timer? _load;
  Timer? _minute;

  /// The marked show: its channel and a moment in it.
  String? _channel;
  late int _moment = DateTime.now().millisecondsSinceEpoch;

  /// The time at the left edge.
  late int _from = _floor(_moment);
  int _span = 4 * _half;
  bool _pressed = false;

  static int _floor(int ms) => ms - ms % _half;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadSoon);
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      setState(() {
        _from = math.max(_from, _floor(now));
        _moment = math.max(_moment, _from);
      });
      _loadSoon();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSoon());
  }

  @override
  void dispose() {
    _load?.cancel();
    _minute?.cancel();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// JioTV's schedules come one channel at a time: only for the rows one stops at.
  void _loadSoon() {
    _load?.cancel();
    _load = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || !_scroll.hasClients) return;
      final state = AppScope.read(context);
      final first = math.max(0, _scroll.offset ~/ _height - 2);
      final count = (_scroll.position.viewportDimension / _height).ceil() + 6;
      unawaited(state.loadGuide(state.guideChannels.skip(first).take(count).toList()));
    });
  }

  int _row(List<Channel> channels) => math.max(0, channels.indexWhere((c) => c.id == _channel));

  static Programme? _showAt(Channel c, int ms) => c.nowAt(ms);

  void _shift(int by) {
    final first = _floor(DateTime.now().millisecondsSinceEpoch);
    setState(() {
      _from = (_from + by).clamp(first, first + _day);
      _moment = _moment.clamp(_from, _from + _span - 1);
    });
  }

  void _moveRow(List<Channel> channels, int by) {
    final row = (_row(channels) + by).clamp(0, channels.length - 1);
    setState(() => _channel = channels[row].id);
    final top = row * _height, view = _scroll.position.viewportDimension;
    final to = (top - (view - _height) / 2).clamp(0.0, _scroll.position.maxScrollExtent);
    if (lite) {
      _scroll.jumpTo(to);
    } else {
      unawaited(_scroll.animateTo(to, duration: Motion.quick, curve: Motion.curve));
    }
  }

  void _moveTime(Channel channel, int by) {
    final show = _showAt(channel, _moment);
    final now = DateTime.now().millisecondsSinceEpoch;
    final to = show == null ? _moment + by * _half : (by > 0 ? show.endMs : show.startMs - 1);
    if (to < _floor(now) || to > _floor(now) + _day) return;
    setState(() {
      // Where that show is seen from: its start, or the left edge when it began earlier.
      _moment = math.max(math.max(_showAt(channel, to)?.startMs ?? to, _floor(now)), 0);
      if (_moment < _from) _from = _floor(_moment);
      while (_moment >= _from + _span) {
        _from += _half;
      }
      _moment = math.max(_moment, _from);
    });
  }

  void _choose(Channel channel, Programme? show, List<Channel> channels) {
    setState(() {
      _channel = channel.id;
      if (show != null) _moment = math.max(show.startMs, _from);
    });
    if (show == null || show.startMs <= DateTime.now().millisecondsSinceEpoch) {
      unawaited(openPlayer(context, channel, channels));
      return;
    }
    final on = AppScope.read(context).toggleReminder(channel, show);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text(on ? 'You will be told when ${show.title} starts.' : 'No reminder for ${show.title}.'),
        ),
      );
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final channels = AppScope.read(context).guideChannels;
    if (channels.isEmpty) return KeyEventResult.ignored;
    final channel = channels[_row(channels)];
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (event is KeyDownEvent) _pressed = true;
      if (event is KeyUpEvent && _pressed) {
        _pressed = false;
        _choose(channel, _showAt(channel, _moment), channels);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (key) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.channelUp:
        _moveRow(channels, -1);
      case LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.channelDown:
        _moveRow(channels, 1);
      case LogicalKeyboardKey.arrowLeft:
        _moveTime(channel, -1);
      case LogicalKeyboardKey.arrowRight:
        _moveTime(channel, 1);
      case LogicalKeyboardKey.escape:
        Navigator.of(context).pop();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static String _clock(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Widget _tap(IconData icon, String label, VoidCallback onTap) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(dimension: 46, child: Icon(icon, size: 22, color: Tok.text)),
    ),
  );

  Widget _cell(AppState state, Channel channel, Programme show, bool marked, double width, List<Channel> channels) {
    final left = math.max(0.0, (show.startMs - _from) / _span * width);
    final right = math.min(width, (show.endMs - _from) / _span * width);
    final now = DateTime.now().millisecondsSinceEpoch;
    final live = show.startMs <= now;
    final color = marked ? Tok.onFill : Tok.text;
    return Positioned(
      left: left,
      width: math.max(0, right - left - 3),
      top: 2,
      bottom: 2,
      child: Semantics(
        button: true,
        label: '${show.title}, ${_clock(show.startMs)}',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => _choose(channel, show, channels),
          child: Container(
            key: marked ? const ValueKey('guide-marked') : null,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: marked ? Tok.fill : Colors.white.withValues(alpha: live ? 0.17 : 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: right - left < 34
                ? null
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        show.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w600, color: color),
                      ),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _clock(show.startMs),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 12, height: 1.3, color: color.withValues(alpha: 0.7)),
                            ),
                          ),
                          if (right - left > 70 && state.isReminded(channel, show)) ...[
                            const SizedBox(width: 5),
                            Icon(CupertinoIcons.bell_fill, size: 11, color: marked ? color : Tok.accent),
                          ],
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _line(AppState state, List<Channel> channels, int i, double names) {
    final channel = channels[i];
    final here = i == _row(channels);
    final marked = here ? _showAt(channel, _moment) : null;
    final shows = [
      for (final p in channel.programmes)
        if (p.endMs > _from && p.startMs < _from + _span) p,
    ];
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _choose(channel, null, channels),
          child: Container(
            width: names - 6,
            height: _height - 4,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: here ? 0.16 : 0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 46,
                  height: 34,
                  child: ClipRRect(borderRadius: BorderRadius.circular(8), child: LogoPlate(channel)),
                ),
                if (names > 130) ...[
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, height: 1.2, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                if (shows.isEmpty)
                  Positioned.fill(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        color: here ? Tok.fill : Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('No schedule', style: TextStyle(fontSize: 13, color: here ? Tok.onFill : Tok.muted)),
                    ),
                  ),
                for (final show in shows) _cell(state, channel, show, identical(show, marked), box.maxWidth, channels),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final channels = state.guideChannels;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 560;
    final gutter = state.isTv ? Tok.gutter(true) : 12.0;
    final names = wide ? 190.0 : 66.0;
    _span = (wide ? 4 : 2) * _half;
    return Scaffold(
      backgroundColor: const Color(0xFF08080C),
      body: SafeArea(
        bottom: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(gutter, state.isTv ? 26 : 8, gutter, 6),
                child: Row(
                  children: [
                    if (!state.isTv || onDesktop)
                      _tap(CupertinoIcons.chevron_back, 'Back', () => Navigator.of(context).pop()),
                    const Expanded(child: PageTitle('TV guide')),
                    if (state.isTv && !onDesktop)
                      const Expanded(
                        child: Text(
                          'OK: watch, or remind me later',
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: Tok.muted),
                        ),
                      )
                    else ...[
                      _tap(CupertinoIcons.chevron_left_circle, 'Earlier', () => _shift(-_span ~/ 2)),
                      _tap(CupertinoIcons.chevron_right_circle, 'Later', () => _shift(_span ~/ 2)),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(gutter + names, 0, gutter, 6),
                child: Row(
                  children: [
                    for (var t = _from; t < _from + _span; t += _half)
                      Expanded(
                        child: Text(
                          _clock(t),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Tok.muted),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: channels.isEmpty
                    ? Notice(
                        icon: CupertinoIcons.calendar,
                        text: state.loading ? 'Loading channels...' : 'None of your channels has a schedule.',
                      )
                    : Focus(
                        focusNode: _focus,
                        autofocus: true,
                        onKeyEvent: _onKey,
                        child: GestureDetector(
                          onHorizontalDragEnd: (d) {
                            final v = d.primaryVelocity ?? 0;
                            if (v.abs() > 200) _shift(v < 0 ? _span ~/ 2 : -_span ~/ 2);
                          },
                          child: ListView.builder(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 24 + MediaQuery.paddingOf(context).bottom),
                            itemExtent: _height,
                            itemCount: channels.length,
                            itemBuilder: (_, i) => _line(state, channels, i, names),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
