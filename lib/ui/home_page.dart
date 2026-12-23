import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import 'channel_widgets.dart';
import 'logo.dart';
import 'motion.dart';
import 'pressable.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onSeeAll, this.active = true});
  final void Function(Source source) onSeeAll;

  /// False while another page is showing; the minute timer then does nothing.
  final bool active;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Timer? _timer;
  int _minute = DateTime.now().millisecondsSinceEpoch ~/ 60000;
  final FocusNode _watchFocus = FocusNode(debugLabel: 'home-watch');
  final FocusNode _retryFocus = FocusNode(debugLabel: 'home-retry');
  bool _retryFocusRequested = false;

  /// Sections move in once, not again when they are scrolled back into view.
  final _shown = <String>{};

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
    CardShape.square => 132,
    CardShape.wide => state.isTv ? 250 : 236,
  };

  /// The show that was watched last, in a picture that runs off the screen and fades into the page.
  /// A channel without one shows its logo, no larger than logos can bear.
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
              fontSize: isTv ? 40 : 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.9,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            nowP == null
                ? channel.source.label
                : '${channel.name}  ·  ${_clock(nowP.startMs)}–${_clock(nowP.endMs)}  ·  ${timeLeft(nowP.endMs, nowMs)}',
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
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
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
                leading: (color) => Heart(filled: favourite, color: favourite ? Tok.live : color),
                onTap: () => toggleFavouriteWithNotice(context, channel),
              ),
            ],
          ),
        ],
      ),
    );

    final pictured = nowP != null && (nowP.photo.isNotEmpty || nowP.poster.isNotEmpty);
    if (!pictured) {
      final logo = SizedBox.square(
        dimension: wide ? 200 : 112,
        child: ClipRRect(borderRadius: BorderRadius.circular(Tok.pictureRadius), child: LogoPlate(channel)),
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, _above(state) + (wide ? 36 : 10), gutter, 0),
        child: wide
            ? Row(children: [Expanded(child: details), const SizedBox(width: 40), logo])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [_brand(0), const SizedBox(height: 8), logo, const SizedBox(height: 18), details],
              ),
      );
    }

    final double height = wide
        ? (screen.height * 0.74).clamp(300.0, 480.0).toDouble()
        : (screen.width * 1.12).clamp(280.0, math.max(280.0, screen.height * 0.54)).toDouble();
    final picture = SizedBox(
      width: wide ? math.min(screen.width * 0.72, height * 16 / 9).floorToDouble() : screen.width,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Entrance(
            key: ValueKey('picture ${channel.id}'),
            offset: Offset.zero,
            child: ShowPicture(channel, upright: !wide, sharp: true, align: const Alignment(0, -0.9)),
          ),
          // Dark above for the menu, and black where the page goes on.
          _Fade(Alignment.topCenter, Alignment.bottomCenter, [wide ? 0.55 : 0, 0, 0, 1], const [0, 0.28, 0.45, 1]),
          if (wide) const _Fade(Alignment.centerLeft, Alignment.centerRight, [1, 1, 0.35, 0], [0, 0.01, 0.4, 0.75]),
        ],
      ),
    );

    if (wide) {
      return Stack(
        children: [
          Positioned(right: 0, top: 0, child: picture),
          Container(
            constraints: BoxConstraints(minHeight: height - 24),
            padding: EdgeInsets.fromLTRB(gutter, _above(state) + 10, gutter, 0),
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: details),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: _above(state) + 10),
        _brand(gutter),
        Stack(
          children: [
            picture,
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, height - 76, gutter, 0),
              child: details,
            ),
          ],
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
        child: AnimatedContainer(
          duration: Motion.quick,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused ? Colors.white : Tok.surface,
            borderRadius: BorderRadius.circular(Tok.pictureRadius),
          ),
          child: Text(
            'See all',
            style: TextStyle(color: focused ? Tok.onFill : Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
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
      height: ChannelRow.heightFor(context) * math.min(lines, items.length),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: (items.length / lines).ceil(),
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (context, page) {
          final own = items.skip(page * lines).take(lines).toList();
          return SizedBox(
            width: width,
            child: Column(
              children: [
                for (final (i, channel) in own.indexed)
                  SizedBox(
                    height: ChannelRow.heightFor(context),
                    child: ChannelRow(channel: channel, list: list, line: i < own.length - 1),
                  ),
              ],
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
            style: const TextStyle(color: Tok.text, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.4),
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
                child: Text('See all', style: TextStyle(color: Tok.accent, fontSize: 15)),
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
    final featured = recent.isNotEmpty ? recent.first : channels.first;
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

/// Black over a picture, in the given strengths from [from] to [to].
class _Fade extends StatelessWidget {
  const _Fade(this.from, this.to, this.strengths, this.stops);
  final Alignment from;
  final Alignment to;
  final List<double> strengths;
  final List<double> stops;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: from,
        end: to,
        colors: [for (final s in strengths) Tok.bg.withValues(alpha: s)],
        stops: stops,
      ),
    ),
  );
}
