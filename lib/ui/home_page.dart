import 'dart:async';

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
  String? _glowing;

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

  static String _timeLeft(int endMs, int nowMs) {
    final mins = ((endMs - nowMs) / 60000).ceil();
    if (mins <= 0) return 'Ending now';
    if (mins >= 60) {
      final h = mins ~/ 60;
      final m = mins % 60;
      return m == 0 ? '$h h left' : '$h h $m min left';
    }
    return '$mins min left';
  }

  /// The shape of the page while the first channels load.
  Widget _loadingBones(AppState state, double gutter) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.only(top: state.isTv ? 24 : 16),
    children: [
      if (!state.isTv) _brand(gutter),
      Shimmer(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Bone(height: state.isTv ? 250 : 330, radius: 28),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(gutter, 26, gutter, 6),
        child: const Text('Loading channels...', style: TextStyle(color: Tok.muted, fontSize: 16)),
      ),
      RowBones(width: _cardWidth(state), gutter: gutter),
    ],
  );

  Widget _nothing(AppState state) {
    final failed = state.warnings.isNotEmpty;
    return Notice(
      icon: failed ? Icons.wifi_off_rounded : Icons.live_tv_rounded,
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
            icon: Icons.refresh,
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

  static double _cardWidth(AppState state) => state.isTv ? 232 : 172;

  Widget _featured(AppState state, Channel channel, int nowMs) {
    final isTv = state.isTv;
    final nowP = channel.nowAt(nowMs);
    final nextP = channel.nextAt(nowMs);
    final favourite = state.isFavourite(channel.id);
    final soft = Colors.white.withValues(alpha: 0.72);
    final details = Entrance(
      key: ValueKey(channel.id),
      index: 2,
      offset: const Offset(24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            channel.source.label,
            style: TextStyle(color: soft, fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          Text(
            channel.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Tok.text,
              fontSize: isTv ? 36 : 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.12,
            ),
          ),
          const SizedBox(height: 12),
          if (nowP != null) ...[
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                LiveBars(size: 13),
                SizedBox(width: 7),
                Text(
                  'On now',
                  style: TextStyle(color: Tok.live, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              nowP.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tok.text, fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 11),
            ProgressLine(nowP.progressAt(nowMs), height: 6),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_clock(nowP.startMs)} - ${_clock(nowP.endMs)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: soft, fontSize: 13),
                  ),
                ),
                Text(
                  _timeLeft(nowP.endMs, nowMs),
                  style: const TextStyle(color: Tok.accent, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ] else
            Text(
              channel.programmes.isNotEmpty
                  ? 'Nothing on now'
                  : channel.description.isNotEmpty
                  ? channel.description
                  : 'No schedule information',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: soft, fontSize: 15),
            ),
          if (nextP != null) ...[
            const SizedBox(height: 8),
            Text(
              'Next: ${nextP.title} at ${_clock(nextP.startMs)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: soft, fontSize: 14),
            ),
          ],
        ],
      ),
    );
    final buttons = Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        PillButton(
          label: 'Watch',
          icon: Icons.play_arrow_rounded,
          primary: true,
          focusNode: _watchFocus,
          onTap: () => openPlayer(context, channel, state.channels),
        ),
        PillButton(
          label: favourite ? 'Favourite' : 'Add to favourites',
          leading: (color) => Heart(filled: favourite, color: favourite ? Tok.accent : color),
          onTap: () => toggleFavouriteWithNotice(context, channel),
        ),
      ],
    );

    Widget logoBox(double width, double height) => Entrance(
      key: ValueKey('logo ${channel.id}'),
      index: 1,
      scaleFrom: 0.86,
      child: SizedBox(width: width, height: height, child: ChannelLogo(channel, padding: 10)),
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: Tok.gutter(isTv)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(gradient: Tok.tile(channel.name), borderRadius: BorderRadius.circular(28)),
        child: CustomPaint(
          painter: const _Waves(),
          child: Padding(
            padding: EdgeInsets.all(isTv ? 28 : 22),
            child: LayoutBuilder(
              builder: (context, box) {
                final text = [details, const SizedBox(height: 20), buttons];
                if (box.maxWidth >= 560) {
                  final width = isTv ? 300.0 : 230.0;
                  return Row(
                    children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: text),
                      ),
                      const SizedBox(width: 28),
                      logoBox(width, width * 9 / 16),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [logoBox(box.maxWidth, 112), const SizedBox(height: 14), ...text],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(
    AppState state,
    List<Channel> items,
    double gutter, {
    Source? seeAllFor,
    List<Channel>? playerList,
    required bool animate,
  }) {
    final width = _cardWidth(state);
    final height = ChannelCard.heightFor(context, width) + 18;
    final list = playerList ?? items;
    final count = items.length + (seeAllFor != null ? 1 : 0);
    return SizedBox(
      height: height,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 9),
        itemCount: count,
        itemBuilder: (context, i) {
          if (i < items.length) {
            return Padding(
              padding: const EdgeInsets.only(right: 16),
              child: SizedBox(
                width: width,
                child: Entrance(
                  index: i,
                  offset: const Offset(36, 0),
                  enabled: animate,
                  child: ChannelCard(channel: items[i], list: list),
                ),
              ),
            );
          }
          final source = seeAllFor!;
          return SizedBox(
            width: width,
            child: Pressable(
              label: 'See all ${source.label}',
              onTap: () => widget.onSeeAll(source),
              builder: (context, focused) => AnimatedContainer(
                duration: Motion.normal,
                decoration: BoxDecoration(
                  color: focused ? Tok.surfaceHigh : Tok.surface,
                  borderRadius: BorderRadius.circular(Tok.radius),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.arrow_forward_rounded, color: Tok.accent, size: 28),
                    const SizedBox(height: 10),
                    const Text(
                      'See all',
                      style: TextStyle(color: Tok.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        source.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Tok.muted, fontSize: 12),
                      ),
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

  Widget _sectionHeader(String title, double gutter, {int? count}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 4),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tok.text, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.3),
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 10),
            Text(count == 1 ? '1 channel' : '$count channels', style: const TextStyle(color: Tok.muted, fontSize: 13)),
          ],
        ],
      ),
    );
  }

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
    if (widget.active && _glowing != featured.id) {
      _glowing = featured.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => ambient.value = Tok.tint(featured.name));
    }

    var order = 1;
    Widget section(String id, String title, Widget Function(bool animate) row, {int? count}) {
      final fresh = _shown.add(id);
      return Entrance(
        key: ValueKey(id),
        index: fresh ? order++ * 3 : 0,
        enabled: fresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 30),
            _sectionHeader(title, gutter, count: count),
            const SizedBox(height: 6),
            row(fresh),
          ],
        ),
      );
    }

    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
      padding: EdgeInsets.only(top: state.isTv ? 24 : 16, bottom: 36 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (!state.isTv) _brand(gutter), // the TV has the logo in its side bar
        Entrance(key: const ValueKey('featured'), scaleFrom: 0.96, child: _featured(state, featured, nowMs)),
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
            (animate) => _row(state, recent, gutter, playerList: recent, animate: animate),
          ),
        for (final source in Source.values)
          if (channels.where((c) => c.source == source).toList() case final own when own.isNotEmpty)
            section(
              source.name,
              source.label,
              (animate) =>
                  _row(state, own.take(20).toList(), gutter, seeAllFor: source, playerList: own, animate: animate),
              count: own.length,
            )
          else if (state.isLoading(source) && _expected(state, source)) ...[
            const SizedBox(height: 30),
            _sectionHeader(source.label, gutter),
            const SizedBox(height: 6),
            RowBones(width: _cardWidth(state), gutter: gutter),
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

/// Signal waves in the corner of the featured channel.
class _Waves extends CustomPainter {
  const _Waves();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.94, size.height * 0.02);
    for (var i = 1; i <= 5; i++) {
      canvas.drawCircle(
        center,
        size.longestSide * 0.15 * i,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 22
          ..color = Colors.white.withValues(alpha: 0.055 - i * 0.008),
      );
    }
  }

  @override
  bool shouldRepaint(_Waves old) => false;
}
