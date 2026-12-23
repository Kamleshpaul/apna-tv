import 'dart:ui' show ImageByteFormat;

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
  const ChannelLogo(this.channel, {super.key, this.padding = 14, this.ink = Colors.white});
  final Channel channel;
  final double padding;

  /// The colour of the initials.
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final initials = channel.name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2)
        .map((w) => w.characters.first.toUpperCase()).join();
    final fallback = Center(
      child: FractionallySizedBox(
        heightFactor: 0.62,
        widthFactor: 0.8,
        child: FittedBox(child: Text(
          initials,
          style: TextStyle(fontSize: 34, height: 1.1, fontWeight: FontWeight.w900, letterSpacing: -1, color: ink),
        )),
      ),
    );
    return Padding(
      padding: EdgeInsets.all(padding),
      child: !channel.logo.startsWith('http')
          ? fallback
          : CachedNetworkImage(
              imageUrl: channel.logo,
              fit: BoxFit.contain,
              memCacheWidth: 480,
              fadeInDuration: Motion.normal,
              placeholder: (_, _) => const SizedBox.shrink(),
              errorWidget: (_, _, _) => fallback,
            ),
    );
  }
}

/// A channel's logo on white glass, or on glass in the channel's colour when the logo itself is
/// white and would disappear.
class LogoTile extends StatefulWidget {
  const LogoTile(this.channel, {super.key, this.padding = 14, this.radius = Tok.radius, this.lit = false});
  final Channel channel;
  final double padding;
  final double radius;
  final bool lit;

  @override
  State<LogoTile> createState() => _LogoTileState();
}

class _LogoTileState extends State<LogoTile> {
  /// Whether the logo at an address is white; every logo is measured once.
  static final _white = <String, bool>{};
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_measure, onError: (_, _) {});

  String get _url => widget.channel.logo;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(LogoTile old) {
    super.didUpdateWidget(old);
    if (old.channel.logo != _url) _look();
  }

  void _look() {
    _stream?.removeListener(_listener);
    _stream = null;
    if (!_url.startsWith('http') || _white.containsKey(_url)) return;
    _stream = ResizeImage(CachedNetworkImageProvider(_url), width: 24).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  Future<void> _measure(ImageInfo info, bool _) async {
    final url = _url;
    try {
      final data = await info.image.toByteData(format: ImageByteFormat.rawStraightRgba);
      if (data != null) _white[url] = isWhiteLogo(data.buffer.asUint8List());
    } catch (_) {
      return; // stays on white, like most logos want
    } finally {
      info.dispose();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coloured = _white[_url] ?? false;
    final edge = Colors.white.withValues(alpha: coloured ? 0.35 : 1);
    return AnimatedContainer(
      duration: Motion.normal,
      decoration: BoxDecoration(
        gradient: coloured
            ? Tok.tile(widget.channel.name, lit: widget.lit)
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.white, Color(0xFFE2E5EC)],
              ),
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(color: edge),
      ),
      child: ChannelLogo(widget.channel, padding: widget.padding, ink: Tok.tint(widget.channel.name)),
    );
  }
}

/// [rgba] is mostly see-through and what there is of it is nearly white.
bool isWhiteLogo(List<int> rgba) {
  var light = 0.0, seen = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3] / 255;
    light += alpha * (rgba[i] * 0.3 + rgba[i + 1] * 0.59 + rgba[i + 2] * 0.11) / 255;
    seen += alpha;
  }
  return seen > 0 && seen < rgba.length / 4 * 0.75 && light / seen > 0.8;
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
      width * 9 / 16 + 24 + MediaQuery.textScalerOf(context).scale(42);

  @override
  Widget build(BuildContext context) {
    final favourite = AppScope.of(context).isFavourite(channel.id);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs);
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
            child: Stack(children: [
              Positioned.fill(child: LogoTile(channel, padding: 16, lit: focused)),
              Positioned(right: 7, top: 7, child: Heart(filled: favourite, size: 17, showEmpty: false)),
            ]),
          ),
          if (now != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 7, 6, 0),
              child: ProgressLine(now.progressAt(nowMs), height: 3),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 7, 6, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(channel.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600)),
                  Text(now?.title ?? (channel.number == null ? channel.group : '${channel.number} · ${channel.group}'), maxLines: 1, overflow: TextOverflow.ellipsis,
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
    final target = AppScope.read(context).isTv ? 160.0 : 150.0;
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
