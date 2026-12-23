import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import 'channel_card.dart';
import 'glass.dart';
import 'motion.dart';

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
