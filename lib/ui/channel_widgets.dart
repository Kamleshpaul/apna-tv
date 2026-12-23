import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import 'glass.dart';
import 'motion.dart';
import 'player_page.dart';
import 'pressable.dart';
import 'theme.dart';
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
      builder: (_) => PlayerPage(channel: channel, list: list),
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

/// The flat colour a logo stands on, and whether the logo brings that colour itself and so has no
/// edges to keep clear of.
typedef LogoGround = ({Color color, bool own});

const _clear = Color(0x1FFFFFFF);
const _paper = Color(0xFFF2F0EB);

/// Looks at the pixels of a logo that is [width] wide. One with a background of its own continues
/// in that colour. The others were drawn for a dark screen and stand on clear glass, unless they are dark themselves.
LogoGround groundOf(List<int> rgba, int width) {
  final height = rgba.length ~/ 4 ~/ width;
  final corners = [
    for (final y in [0, height - 1])
      for (final x in [0, width - 1]) (y * width + x) * 4,
  ];
  if (corners.every((i) => rgba[i + 3] > 240)) {
    int mean(int channel) => corners.fold(0, (sum, i) => sum + rgba[i + channel]) ~/ corners.length;
    return (color: Color.fromARGB(255, mean(0), mean(1), mean(2)), own: true);
  }
  var light = 0.0, seen = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3] / 255;
    light += alpha * (rgba[i] * 0.3 + rgba[i + 1] * 0.59 + rgba[i + 2] * 0.11) / 255;
    seen += alpha;
  }
  return (color: seen > 0 && light / seen < 0.22 ? _paper : _clear, own: false);
}

/// A channel's logo on a flat ground that fills the whole space; without a logo, its name.
class LogoPlate extends StatefulWidget {
  const LogoPlate(this.channel, {super.key, this.foot = 0});
  final Channel channel;

  /// Height at the bottom that something else covers.
  final double foot;

  @override
  State<LogoPlate> createState() => _LogoPlateState();
}

class _LogoPlateState extends State<LogoPlate> {
  /// Every logo is measured once.
  static final _grounds = <String, LogoGround>{};
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_measure, onError: (_, _) {});

  String get _url => widget.channel.logo;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(LogoPlate old) {
    super.didUpdateWidget(old);
    if (old.channel.logo != _url) _look();
  }

  void _look() {
    _stream?.removeListener(_listener);
    _stream = null;
    if (!_url.startsWith('http') || _grounds.containsKey(_url)) return;
    _stream = ResizeImage(CachedNetworkImageProvider(_url), width: 24).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  Future<void> _measure(ImageInfo info, bool _) async {
    final url = _url;
    final width = info.image.width;
    try {
      final data = await info.image.toByteData(format: ImageByteFormat.rawStraightRgba);
      if (data != null) _grounds[url] = groundOf(data.buffer.asUint8List(), width);
    } catch (_) {
      return; // stays on glass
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
    final ground = _grounds[_url] ?? (color: _clear, own: false);
    final size = ground.own ? 1.0 : 0.68;
    // The rest of the name is next to the picture.
    final name = Center(
      child: Text(
        widget.channel.name.trim().split(RegExp(r'\s+')).first,
        maxLines: 1,
        softWrap: false,
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -1, color: Tok.muted),
      ),
    );
    final fallback = FittedBox(fit: BoxFit.scaleDown, child: name);
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: Motion.normal,
        color: ground.color,
        // A black plate would have no edge on a black page.
        foregroundDecoration: BoxDecoration(
          border: ground.own && ground.color.computeLuminance() < 0.004 ? Border.all(color: Tok.hairline) : null,
        ),
        alignment: Alignment.center,
        padding: EdgeInsets.only(bottom: widget.foot),
        child: FractionallySizedBox(
          widthFactor: size,
          heightFactor: size,
          child: !_url.startsWith('http')
              ? fallback
              : CachedNetworkImage(
                  imageUrl: _url,
                  fit: BoxFit.contain,
                  memCacheWidth: 480,
                  fadeInDuration: Motion.normal,
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

/// The picture of what's on now, filling the space, or the channel's logo when there is none.
class ShowPicture extends StatelessWidget {
  const ShowPicture(
    this.channel, {
    super.key,
    this.upright = false,
    this.sharp = false,
    this.align = Alignment.center,
    this.foot = 0,
  });
  final Channel channel;

  /// Prefer the poster to the wide photo.
  final bool upright;

  /// Large enough to fill a screen.
  final bool sharp;
  final Alignment align;

  /// See [LogoPlate.foot].
  final double foot;

  @override
  Widget build(BuildContext context) {
    final now = channel.nowAt(DateTime.now().millisecondsSinceEpoch);
    final choice = [
      if (now != null) ...upright ? [now.poster, now.photo] : [now.photo, now.poster],
    ];
    final url = choice.firstWhere((u) => u.startsWith('http'), orElse: () => '');
    if (url.isEmpty) return LogoPlate(channel, foot: foot);
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      alignment: align,
      memCacheWidth: sharp ? 1280 : (upright ? 420 : 640),
      fadeInDuration: Motion.normal,
      placeholder: (_, _) => const ColoredBox(color: _clear),
      errorWidget: (_, _, _) => LogoPlate(channel, foot: foot),
    );
  }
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

/// Where a card will be once its channel has loaded.
class _CardBones extends StatelessWidget {
  const _CardBones(this.shape);
  final CardShape shape;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AspectRatio(
        aspectRatio: shape.ratio,
        child: const Bone(radius: Tok.pictureRadius),
      ),
      const SizedBox(height: 11),
      const Bone(width: 96, height: 11, radius: 3),
      const SizedBox(height: 7),
      const Bone(width: 64, height: 9, radius: 3),
    ],
  );
}

/// A row of empty cards, for a row that is still loading.
class RowBones extends StatelessWidget {
  const RowBones({super.key, required this.width, required this.gutter, this.shape = CardShape.poster});
  final double width;
  final double gutter;
  final CardShape shape;

  @override
  Widget build(BuildContext context) => Shimmer(
    child: SizedBox(
      height: ChannelCard.heightFor(context, width, shape) + 18,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 9),
        itemCount: 8,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) => SizedBox(width: width, child: _CardBones(shape)),
      ),
    ),
  );
}

/// All of [channels], built as they scroll into view: posters when most are JioTV's, otherwise
/// squares on a television and a programme guide on a phone. Without [channels], empty cards.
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
  bool _posters = true;

  @override
  void initState() {
    super.initState();
    _count();
  }

  @override
  void didUpdateWidget(ChannelGrid old) {
    super.didUpdateWidget(old);
    if (!identical(old.channels, widget.channels)) _count();
  }

  void _count() {
    final channels = widget.channels ?? const [];
    _posters = channels.isEmpty || channels.where((c) => c.source == Source.jio).length * 2 > channels.length;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final padding = widget.padding;
      final channels = widget.channels;
      final isTv = AppScope.read(context).isTv;
      final rows = !_posters && !isTv;
      final shape = _posters ? CardShape.poster : CardShape.square;
      const gap = 12.0;
      final width = box.maxWidth - padding.horizontal;
      final target = rows ? 320.0 : (isTv ? 112.0 : 104.0);
      final columns = ((width + gap) ~/ (target + gap)).clamp(1, 8);
      final cardWidth = (width - gap * (columns - 1)) / columns;
      final grid = GridView.builder(
        padding: padding,
        physics: channels == null ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: rows ? 10 : 16,
          mainAxisExtent: rows ? ChannelRow.heightFor(context) + 4 : ChannelCard.heightFor(context, cardWidth, shape),
        ),
        itemCount: channels?.length ?? columns * 5,
        itemBuilder: (_, i) => channels == null
            ? _CardBones(shape)
            : Entrance(
                key: ValueKey(channels[i].id),
                index: i ~/ columns + i % columns,
                enabled: _since.elapsedMilliseconds < 400,
                child: rows
                    ? Glass(
                        radius: 26,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: ChannelRow(channel: channels[i], list: channels, line: false),
                        ),
                      )
                    : ChannelCard(channel: channels[i], list: channels, shape: shape),
              ),
      );
      return channels == null ? Shimmer(child: grid) : grid;
    },
  );
}
