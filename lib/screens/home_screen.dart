import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import '../widgets/channel_card.dart';
import '../widgets/channel_menu.dart';
import '../widgets/channel_grid.dart';
import '../widgets/glass.dart';
import '../widgets/logo.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/show_picture.dart';
import '../widgets/wallpaper.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onSeeAll, this.active = true});
  final void Function(Source source) onSeeAll;

  /// False while another page is showing; the minute timer then does nothing.
  final bool active;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _timer;
  int _minute = DateTime.now().millisecondsSinceEpoch ~/ 60000;
  final FocusNode _watchFocus = FocusNode(debugLabel: 'home-watch');
  final FocusNode _retryFocus = FocusNode(debugLabel: 'home-retry');
  bool _retryFocusRequested = false;

  /// Sections move in once, not again when they are scrolled back into view.
  final _shown = <String>{};

  /// The show the wallpaper was last coloured after.
  String? _coloured;

  @override
  void initState() {
    super.initState();
    // Take initial focus explicitly once. (autofocus would re-fire on
    // rebuilds while the rail animates and steal focus back from it.)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppScope.read(context).isTv) _watchFocus.requestFocus();
    });
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || !widget.active) return;
      final m = DateTime.now().millisecondsSinceEpoch ~/ 60000;
      if (m != _minute) {
        _minute = m;
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watchFocus.dispose();
    _retryFocus.dispose();
    super.dispose();
  }

  int _favourites = 0;

  /// The card under the remote may be the favourite that was just removed.
  void _keepFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus is FocusScopeNode || focus.context == null) _watchFocus.requestFocus();
  });

  static String _clock(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// The shape of the page while the first channels load.
  Widget _loadingBones(AppState state, double gutter) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.only(top: _above(state) + 10),
    children: [
      if (!state.isTv) _brand(gutter),
      SizedBox(height: state.isTv ? 120 : 250),
      Shimmer(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Bone(width: 260, height: 30, radius: 4),
              SizedBox(height: 14),
              Bone(width: 180, height: 14, radius: 4),
            ],
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(gutter, 26, gutter, 6),
        child: const Text('Loading channels...', style: TextStyle(color: Tok.muted, fontSize: 16)),
      ),
      RowBones(width: _cardWidth(state, CardShape.poster), gutter: gutter),
    ],
  );

  Widget _nothing(AppState state) {
    final failed = state.warnings.isNotEmpty;
    return Notice(
      icon: failed ? CupertinoIcons.wifi_slash : CupertinoIcons.tv,
      title: failed ? 'Channels could not be loaded' : 'No channels yet',
      text: failed ? 'Some sources could not be loaded.' : 'Nothing to watch yet. Try reloading.',
      action: Column(
        children: [
          for (final w in state.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                w,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Tok.muted, fontSize: 13),
              ),
            ),
          const SizedBox(height: 8),
          PillButton(
            label: 'Retry',
            icon: CupertinoIcons.arrow_clockwise,
            primary: true,
            focusNode: _retryFocus,
            onTap: () => unawaited(state.refresh(force: true)),
          ),
        ],
      ),
    );
  }

  static Widget _brand(double gutter) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 16),
    child: const Row(
      children: [
        LogoMark(size: 40),
        SizedBox(width: 12),
        Padding(padding: EdgeInsets.only(top: 5), child: Wordmark(width: 100)),
      ],
    ),
  );

  static double _cardWidth(AppState state, CardShape shape) => switch (shape) {
    CardShape.poster => state.isTv ? 132 : 124,
    CardShape.square => state.isTv ? 132 : 112,
    CardShape.wide => state.isTv ? 264 : 268,
  };

  /// The show that was watched last: a large card with its text on glass on a phone, a picture that
  /// melts into the wallpaper on wide screens. A channel without one shows its logo.
  Widget _featured(AppState state, Channel channel, int nowMs) {
    final isTv = state.isTv;
    final gutter = Tok.gutter(isTv);
    final screen = MediaQuery.sizeOf(context);
    final wide = isTv || screen.width >= 560;
    final nowP = channel.nowAt(nowMs);
    final nextP = channel.nextAt(nowMs);
    final favourite = state.isFavourite(channel.id);
    const soft = TextStyle(color: Tok.muted, fontSize: 14, height: 1.45);
    final details = Entrance(
      key: ValueKey(channel.id),
      index: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            nowP?.title ?? channel.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Tok.text,
              fontSize: isTv ? 38 : 25,
              fontWeight: FontWeight.w700,
              letterSpacing: isTv ? -1.4 : -0.8,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            nowP == null
                ? channel.source.label
                : [
                    channel.name,
                    if (wide) '${_clock(nowP.startMs)}–${_clock(nowP.endMs)}',
                    timeLeft(nowP.endMs, nowMs),
                  ].join('  ·  '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Tok.text, fontSize: 15, height: 1.4, fontWeight: FontWeight.w500),
          ),
          if (nextP != null)
            Text(
              'Next: ${nextP.title} at ${_clock(nextP.startMs)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: soft,
            )
          else if (nowP == null && channel.description.isNotEmpty)
            Text(channel.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: soft),
          SizedBox(height: wide ? 18 : 14),
          Wrap(
            spacing: 10,
            runSpacing: 12,
            children: [
              PillButton(
                label: 'Watch',
                icon: CupertinoIcons.play_fill,
                primary: true,
                focusNode: _watchFocus,
                onTap: () => openPlayer(context, channel, state.channels),
              ),
              PillButton(
                label: favourite ? 'Favourite' : 'Add to favourites',
                round: true,
                leading: (color) => Heart(filled: favourite, color: favourite ? Tok.live : color),
                onTap: () => showChannelMenu(context, channel),
              ),
            ],
          ),
        ],
      ),
    );

    final pictured = nowP != null && (nowP.photo.isNotEmpty || nowP.poster.isNotEmpty);
    if (!pictured) {
      final logo = SizedBox.square(
        dimension: wide ? 200 : 104,
        child: Cut(radius: wide ? 44 : 26, child: LogoPlate(channel)),
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, _above(state) + (wide ? 36 : 10), gutter, 0),
        child: wide
            ? Row(
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 40),
                  logo,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _brand(0),
                  Glass(
                    radius: 36,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [logo, const SizedBox(height: 16), details],
                      ),
                    ),
                  ),
                ],
              ),
      );
    }

    if (!wide) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter - 4, _above(state) + 10, gutter - 4, 0),
        child: Column(
          children: [
            _brand(4),
            Cut(
              radius: 38,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ShowPicture(channel, upright: true, sharp: true, align: const Alignment(0, -0.9)),
                  ),
                  Container(
                    constraints: BoxConstraints(
                      minHeight: math.max(280, math.min(screen.width * 1.24, screen.height * 0.58)),
                    ),
                    alignment: Alignment.bottomCenter,
                    padding: const EdgeInsets.fromLTRB(10, 90, 10, 10),
                    child: Glass(
                      radius: 28,
                      blur: true,
                      shade: 0.34,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: details,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final melted = [nowP.photo, nowP.poster].firstWhere((u) => u.startsWith('http'), orElse: () => '');
    final double height = (screen.height * 0.74).clamp(300.0, 480.0).toDouble();
    return Stack(
      children: [
        Positioned(
          right: 0,
          top: 0,
          width: math.min(screen.width * 0.72, height * 16 / 9).floorToDouble(),
          height: height,
          child: lite && melted.isNotEmpty
              ? MeltedPicture(melted)
              : _Melt(
                  from: Alignment.bottomCenter,
                  to: Alignment.topCenter,
                  until: 0.6,
                  child: _Melt(
                    from: Alignment.centerLeft,
                    to: Alignment.centerRight,
                    until: 0.7,
                    child: Entrance(
                      key: ValueKey('picture ${channel.id}'),
                      offset: Offset.zero,
                      child: ShowPicture(channel, sharp: true, align: const Alignment(0, -0.9)),
                    ),
                  ),
                ),
        ),
        Container(
          constraints: BoxConstraints(minHeight: height - 24),
          padding: EdgeInsets.fromLTRB(gutter, _above(state) + 10, gutter, 0),
          alignment: Alignment.bottomLeft,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: details),
        ),
      ],
    );
  }

  /// What covers the top of the page: the television's menu, or the phone's clock.
  double _above(AppState state) => state.isTv ? tvMenuHeight : MediaQuery.paddingOf(context).top;

  Widget _row(
    AppState state,
    List<Channel> items,
    double gutter, {
    required CardShape shape,
    Source? seeAllFor,
    List<Channel>? playerList,
    required bool animate,
  }) {
    final width = _cardWidth(state, shape);
    final list = playerList ?? items;
    // A remote can't easily reach a link in the heading, so there it is the last card.
    final more = state.isTv ? seeAllFor : null;
    return SizedBox(
      height: ChannelCard.heightFor(context, width, shape) + 18,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 9),
        itemCount: items.length + (more != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => SizedBox(
          width: width,
          child: i == items.length
              ? _seeAllCard(more!, shape)
              : Entrance(
                  index: i,
                  offset: const Offset(36, 0),
                  enabled: animate,
                  child: ChannelCard(channel: items[i], list: list, shape: shape),
                ),
        ),
      ),
    );
  }

  Widget _seeAllCard(Source source, CardShape shape) => Pressable(
    label: 'See all ${source.label}',
    glow: false,
    frame: false,
    onTap: () => widget.onSeeAll(source),
    builder: (context, focused) => Align(
      alignment: Alignment.topCenter,
      child: AspectRatio(
        aspectRatio: shape.ratio,
        child: Glass(
          radius: Tok.pictureRadius,
          light: focused ? 1 : 0.1,
          child: Center(
            child: Text(
              'See all',
              style: TextStyle(color: focused ? Tok.onFill : Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    ),
  );

  /// Pages of a programme guide, three channels each, to swipe through on a phone.
  Widget _guide(List<Channel> items, List<Channel> list, double gutter) {
    const lines = 3;
    final width = math.min(MediaQuery.sizeOf(context).width - gutter * 2 - 26, 380.0);
    return SizedBox(
      height: ChannelRow.heightFor(context) * math.min(lines, items.length) + 12,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: (items.length / lines).ceil(),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, page) {
          final own = items.skip(page * lines).take(lines).toList();
          return SizedBox(
            width: width,
            child: Glass(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                child: Column(
                  children: [
                    for (final (i, channel) in own.indexed)
                      SizedBox(
                        height: ChannelRow.heightFor(context),
                        child: ChannelRow(channel: channel, list: list, line: i < own.length - 1),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sectionHeader(String title, double gutter, {Source? seeAll}) => Padding(
    padding: EdgeInsets.symmetric(horizontal: gutter),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Tok.text, fontSize: 21, fontWeight: FontWeight.w600, letterSpacing: -0.6),
          ),
        ),
        if (seeAll != null)
          Semantics(
            button: true,
            label: 'See all ${seeAll.label}',
            excludeSemantics: true,
            onTap: () => widget.onSeeAll(seeAll),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onSeeAll(seeAll),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 0, 12),
                child: Row(
                  children: [
                    Text('See all', style: TextStyle(color: Tok.muted, fontSize: 15)),
                    SizedBox(width: 4),
                    Icon(CupertinoIcons.chevron_right, size: 14, color: Tok.muted),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final gutter = Tok.gutter(state.isTv);
    final channels = state.channels;
    if (channels.isEmpty && !state.loading && state.isTv && !_retryFocusRequested) {
      _retryFocusRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _retryFocus.requestFocus();
      });
    }
    if (channels.isEmpty) return state.loading ? _loadingBones(state, gutter) : _nothing(state);

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final recent = state.recent;
    final favourites = state.favourites;
    if (favourites.length < _favourites && state.isTv && widget.active) _keepFocus();
    _favourites = favourites.length;
    final featured = recent.isNotEmpty ? recent.first : channels.first;
    if (widget.active && _coloured != '${featured.id} ${featured.nowAt(nowMs)?.title}') {
      _coloured = '${featured.id} ${featured.nowAt(nowMs)?.title}';
      WidgetsBinding.instance.addPostFrameCallback((_) => wallpaperOf(featured));
    }

    var order = 1;
    Widget section(String id, String title, Widget Function(bool animate) row, {Source? seeAll}) {
      final fresh = _shown.add(id);
      return Entrance(
        key: ValueKey(id),
        index: fresh ? order++ * 3 : 0,
        enabled: fresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 30),
            _sectionHeader(title, gutter, seeAll: state.isTv ? null : seeAll),
            const SizedBox(height: 6),
            row(fresh),
          ],
        ),
      );
    }

    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
      padding: EdgeInsets.only(bottom: 36 + MediaQuery.paddingOf(context).bottom),
      children: [
        _featured(state, featured, nowMs),
        if (state.warnings.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final w in state.warnings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(w, style: const TextStyle(color: Tok.muted, fontSize: 13)),
                  ),
              ],
            ),
          ),
        if (favourites.isNotEmpty)
          section(
            'favourites',
            'Favourites',
            (animate) => _row(state, favourites, gutter, shape: CardShape.wide, animate: animate),
          ),
        if (recent.isNotEmpty)
          section(
            'recent',
            'Continue watching',
            (animate) => _row(
              state,
              // The first one is in the large picture already.
              recent.length > 1 ? recent.sublist(1) : recent,
              gutter,
              shape: CardShape.wide,
              playerList: recent,
              animate: animate,
            ),
          ),
        for (final source in Source.values)
          if (channels.where((c) => c.source == source).toList() case final own when own.isNotEmpty)
            section(
              source.name,
              source.label,
              (animate) => state.isTv || source == Source.jio
                  ? _row(
                      state,
                      own.take(20).toList(),
                      gutter,
                      shape: CardShape.of(source),
                      seeAllFor: source,
                      playerList: own,
                      animate: animate,
                    )
                  : _guide(own.take(18).toList(), own, gutter),
              seeAll: source,
            )
          else if (state.isLoading(source) && _expected(state, source)) ...[
            const SizedBox(height: 30),
            _sectionHeader(source.label, gutter),
            const SizedBox(height: 6),
            RowBones(width: _cardWidth(state, CardShape.of(source)), gutter: gutter, shape: CardShape.of(source)),
          ],
      ],
    );
  }

  static bool _expected(AppState state, Source source) => switch (source) {
    Source.jio => state.jioSignedIn,
    Source.samsung => state.settings.samsungEnabled,
    Source.iptvOrg => state.settings.iptvEnabled,
    Source.playlist => state.settings.playlists.isNotEmpty,
  };
}

/// Lets [child] vanish towards [from]; from [until] of the way to [to] on it is all there.
class _Melt extends StatelessWidget {
  const _Melt({required this.from, required this.to, required this.until, required this.child});
  final Alignment from;
  final Alignment to;
  final double until;
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (box) => LinearGradient(
      begin: from,
      end: to,
      colors: const [Colors.transparent, Colors.black],
      stops: [0.02, until],
    ).createShader(box),
    child: child,
  );
}
