import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import 'motion.dart';
import 'player_page.dart';
import 'pressable.dart';
import 'theme.dart';

/// Opens the full-screen player, growing out of the widget [context] belongs to when that is a
/// tile. Channel up/down moves through [list].
Future<void> openPlayer(BuildContext context, Channel channel, List<Channel> list) {
  final navigator = Navigator.of(context, rootNavigator: true);
  Rect? from;
  if (context.findRenderObject() case final RenderBox box when box.hasSize && box.size.height < 400) {
    from = box.localToGlobal(Offset.zero, ancestor: navigator.context.findRenderObject()) & box.size;
  }
  return navigator.push(GrowRoute<void>(from: from, builder: (_) => PlayerPage(channel: channel, list: list)));
}

void toggleFavouriteWithNotice(BuildContext context, Channel c) {
  final added = AppScope.read(context).toggleFavourite(c);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      content: Text(added ? '${c.name} added to favourites' : '${c.name} removed from favourites'),
    ));
}

/// A channel's logo, or its initials when there is none or it can't load.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo(this.channel, {super.key, this.padding = 14});
  final Channel channel;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final initials = channel.name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2)
        .map((w) => w.characters.first.toUpperCase()).join();
    final fallback = Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          initials,
          style: TextStyle(
            fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 1, color: Colors.white.withValues(alpha: 0.85)),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.all(padding),
      child: !channel.logo.startsWith('http')
          ? fallback
          : CachedNetworkImage(
              imageUrl: channel.logo,
              fit: BoxFit.contain,
              memCacheWidth: 320,
              fadeInDuration: Motion.normal,
              placeholder: (_, _) => const SizedBox.shrink(),
              errorWidget: (_, _, _) => fallback,
            ),
    );
  }
}

/// A 16:9 logo tile in the channel's colour, with the name and what's on now below. Hold to add
/// to favourites.
class ChannelCard extends StatelessWidget {
  const ChannelCard({super.key, required this.channel, required this.list, this.autofocus = false});
  final Channel channel;
  final List<Channel> list;
  final bool autofocus;

  /// Height for a card of [width]: the tile plus two text lines, at the user's text size.
  static double heightFor(BuildContext context, double width) =>
      width * 9 / 16 + 14 + MediaQuery.textScalerOf(context).scale(42);

  @override
  Widget build(BuildContext context) {
    final favourite = AppScope.of(context).isFavourite(channel.id);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs);
    final corner = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.7));
    return Pressable(
      autofocus: autofocus,
      scale: 1.07,
      glow: false,
      onTap: () => openPlayer(context, channel, list),
      onLongPress: () => toggleFavouriteWithNotice(context, channel),
      onFocus: () => ambient.value = Tok.tint(channel.name),
      builder: (context, focused) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: AnimatedContainer(
              duration: Motion.normal,
              decoration: BoxDecoration(
                gradient: Tok.tile(channel.name, lit: focused),
                borderRadius: BorderRadius.circular(Tok.radius),
              ),
              child: Stack(children: [
                Positioned.fill(child: ChannelLogo(channel, padding: 18)),
                if (channel.number != null) Positioned(left: 10, top: 7, child: Text('${channel.number}', style: corner)),
                Positioned(right: 8, top: 8, child: Heart(filled: favourite, size: 17, showEmpty: false)),
                if (now != null)
                  Positioned(left: 10, right: 10, bottom: 8, child: ProgressLine(now.progressAt(nowMs), height: 3)),
              ]),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 7, 6, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(channel.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600)),
                  Text(now?.title ?? channel.group, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, height: 1.4, color: Tok.muted)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Where a card will be once its channel has loaded.
class _CardBones extends StatelessWidget {
  const _CardBones();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AspectRatio(aspectRatio: 16 / 9, child: Bone()),
      SizedBox(height: 10),
      Bone(width: 96, height: 11, radius: 6),
      SizedBox(height: 7),
      Bone(width: 64, height: 9, radius: 6),
    ],
  );
}

/// A row of empty cards, for a row that is still loading.
class RowBones extends StatelessWidget {
  const RowBones({super.key, required this.width, required this.gutter});
  final double width;
  final double gutter;

  @override
  Widget build(BuildContext context) => Shimmer(
    child: SizedBox(
      height: ChannelCard.heightFor(context, width) + 18,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 9),
        itemCount: 8,
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (_, _) => SizedBox(width: width, child: const _CardBones()),
      ),
    ),
  );
}

/// A lazily built grid of [ChannelCard]s that fits as many columns as the width allows.
/// Without [channels] it shows empty cards.
class ChannelGrid extends StatefulWidget {
  const ChannelGrid({super.key, required this.channels, required this.padding});
  final List<Channel>? channels;
  final EdgeInsets padding;

  @override
  State<ChannelGrid> createState() => _ChannelGridState();
}

class _ChannelGridState extends State<ChannelGrid> {
  /// Cards that come in while scrolling are simply there; only the first screen dances in.
  final _since = Stopwatch()..start();

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    const gap = 16.0;
    final padding = widget.padding;
    final channels = widget.channels;
    final width = box.maxWidth - padding.horizontal;
    final target = AppScope.read(context).isTv ? 190.0 : 150.0;
    final columns = ((width + gap) ~/ (target + gap)).clamp(2, 8);
    final cardWidth = (width - gap * (columns - 1)) / columns;
    final grid = GridView.builder(
      padding: padding,
      physics: channels == null ? const NeverScrollableScrollPhysics() : null,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: gap,
        mainAxisSpacing: gap,
        mainAxisExtent: ChannelCard.heightFor(context, cardWidth),
      ),
      itemCount: channels?.length ?? columns * 5,
      itemBuilder: (_, i) => channels == null
          ? const _CardBones()
          : Entrance(
              key: ValueKey(channels[i].id),
              index: i ~/ columns + i % columns,
              scaleFrom: 0.92,
              enabled: _since.elapsedMilliseconds < 400,
              child: ChannelCard(channel: channels[i], list: channels),
            ),
    );
    return channels == null ? Shimmer(child: grid) : grid;
  });
}
