import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../screens/player_screen.dart';
import '../theme/theme.dart';
import 'glass.dart';
import 'motion.dart';
import 'pressable.dart';
import 'show_picture.dart';
import 'wallpaper.dart';

/// Opens the full-screen player, growing out of the widget [context] belongs to when that is a
/// tile. Channel up/down moves through [list].
Future<void> openPlayer(BuildContext context, Channel channel, List<Channel> list) {
  final navigator = Navigator.of(context, rootNavigator: true);
  Rect? from;
  if (context.findRenderObject() case final RenderBox box when box.hasSize && box.size.height < 400) {
    from = box.localToGlobal(Offset.zero, ancestor: navigator.context.findRenderObject()) & box.size;
  }
  return navigator.push(
    GrowRoute<void>(
      from: from,
      builder: (_) => PlayerScreen(channel: channel, list: list),
    ),
  );
}

void toggleFavouriteWithNotice(BuildContext context, Channel c) {
  final added = AppScope.read(context).toggleFavourite(c);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(added ? '${c.name} added to favourites' : '${c.name} removed from favourites'),
      ),
    );
}

/// `12 min left`, for something that ends at [endMs].
String timeLeft(int endMs, int nowMs) {
  final minutes = ((endMs - nowMs) / 60000).ceil();
  if (minutes <= 0) return 'Ending now';
  final (h, m) = (minutes ~/ 60, minutes % 60);
  return [if (h > 0) '$h h', if (m > 0) '$m min', 'left'].join(' ');
}

/// Cuts [child] like an icon and gives it an edge of light; a white frame while the remote is on it.
class Cut extends StatelessWidget {
  const Cut({super.key, required this.child, this.focused = false, this.radius = Tok.pictureRadius});
  final Widget child;
  final bool focused;
  final double radius;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Motion.quick,
    foregroundDecoration: ShapeDecoration(
      shape: Tok.shape(
        radius,
        side: BorderSide(
          color: Colors.white.withValues(alpha: focused ? 1 : 0.2),
          width: focused ? 3 : 1,
        ),
      ),
    ),
    child: ClipRSuperellipse(borderRadius: BorderRadius.circular(radius), child: child),
  );
}

/// The show, and below it the channel. Without a guide: the channel and its kind.
class _Caption extends StatelessWidget {
  const _Caption(this.channel, {this.withTime = false, this.size = 14});
  final Channel channel;
  final bool withTime;
  final double size;

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs);
    final small = TextStyle(fontSize: size - 1.5, height: 1.4, color: Tok.muted);
    Text line(String text, TextStyle style) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line(now?.title ?? channel.name, TextStyle(fontSize: size, height: 1.3, fontWeight: FontWeight.w600)),
        LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (AppScope.of(context).isFavourite(channel.id)) ...[
                Heart(filled: true, size: size - 2, showEmpty: false),
                const SizedBox(width: 4),
              ],
              Flexible(child: line(now == null ? channel.group : channel.name, small)),
              if (now != null && withTime)
                // The name gives way first, but not all of it.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * 0.66),
                  child: line('  ·  ${timeLeft(now.endMs, nowMs)}', small),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How a [ChannelCard]'s picture is cut.
enum CardShape {
  /// Like the poster of a film; JioTV has one for every show.
  poster(3 / 4),

  /// Like the logos of Samsung TV Plus.
  square(1),
  wide(16 / 9);

  const CardShape(this.ratio);
  final double ratio;

  static CardShape of(Source source) => source == Source.jio ? poster : square;
}

/// What's on a channel: its picture and two lines of text. Hold to add to favourites.
class ChannelCard extends StatelessWidget {
  const ChannelCard({super.key, required this.channel, required this.list, this.shape = CardShape.wide});
  final Channel channel;
  final List<Channel> list;
  final CardShape shape;

  /// Height for a card of [width], at the user's text size.
  static double heightFor(BuildContext context, double width, CardShape shape) =>
      width / shape.ratio + (shape == CardShape.wide ? 0 : 10 + MediaQuery.textScalerOf(context).scale(42));

  @override
  Widget build(BuildContext context) => Pressable(
    scale: 1.06,
    onFocus: () => wallpaperOf(channel),
    glow: false,
    frame: false,
    onTap: () => openPlayer(context, channel, list),
    onLongPress: () => toggleFavouriteWithNotice(context, channel),
    builder: (context, focused) => shape == CardShape.wide
        ? _wide(context, focused)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: shape.ratio,
                child: Cut(
                  focused: focused,
                  child: ShowPicture(channel, upright: shape == CardShape.poster),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: OverflowBox(alignment: Alignment.topLeft, maxHeight: double.infinity, child: _Caption(channel)),
              ),
            ],
          ),
  );

  /// The picture with its text on a strip of glass, like a player.
  Widget _wide(BuildContext context, bool focused) => Cut(
    focused: focused,
    radius: 26,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ShowPicture(channel, foot: 62),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Glass(
              radius: 18,
              blur: !AppScope.of(context).isTv,
              shade: AppScope.of(context).isTv ? 0.6 : 0.3,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 8, 8),
                child: Row(
                  children: [
                    Expanded(child: _Caption(channel, withTime: true)),
                    const SizedBox(width: 8),
                    const PlayDot(),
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

/// The round play sign on whatever starts a channel.
class PlayDot extends StatelessWidget {
  const PlayDot({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle),
    child: const Padding(
      padding: EdgeInsets.only(left: 2),
      child: Icon(CupertinoIcons.play_fill, size: 15, color: Colors.white),
    ),
  );
}

/// A channel as a line in a list on glass.
class ChannelRow extends StatelessWidget {
  const ChannelRow({super.key, required this.channel, required this.list, this.line = true});
  final Channel channel;
  final List<Channel> list;

  /// Draws a hairline below, to part it from the next.
  final bool line;

  static double heightFor(BuildContext context) => math.max(58, MediaQuery.textScalerOf(context).scale(44)) + 20;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: 1,
    glow: false,
    radius: Tok.radius,
    onFocus: () => wallpaperOf(channel),
    onTap: () => openPlayer(context, channel, list),
    onLongPress: () => toggleFavouriteWithNotice(context, channel),
    builder: (context, focused) => Row(
      children: [
        SizedBox.square(dimension: 58, child: Cut(radius: 15, child: ShowPicture(channel, upright: true))),
        const SizedBox(width: 13),
        Expanded(
          child: Container(
            height: double.infinity,
            decoration: BoxDecoration(
              border: line ? const Border(bottom: BorderSide(color: Tok.hairline)) : null,
            ),
            child: Row(
              children: [
                Expanded(child: _Caption(channel, withTime: true, size: 15)),
                const SizedBox(width: 10),
                const PlayDot(),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
