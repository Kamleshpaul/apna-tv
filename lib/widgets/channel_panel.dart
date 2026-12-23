import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import 'motion.dart';
import 'pressable.dart';

/// The channels of the player in a panel at its right, with the video going on beside it. Gives
/// back the one that was chosen.
Future<Channel?> showChannelPanel(BuildContext context, List<Channel> channels, Channel current) =>
    showGeneralDialog<Channel>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.transparent,
      transitionDuration: lite ? Duration.zero : Motion.normal,
      pageBuilder: (context, _, _) => Align(alignment: Alignment.centerRight, child: _Panel(channels, current)),
      transitionBuilder: (context, a, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: a, curve: Motion.curve)),
        child: child,
      ),
    );

class _Panel extends StatefulWidget {
  const _Panel(this.channels, this.current);
  final List<Channel> channels;
  final Channel current;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
  static const _height = 62.0;
  late final int _at = widget.channels.indexWhere((c) => c.id == widget.current.id);
  late final _scroll = ScrollController(initialScrollOffset: math.max(0, (_at - 2) * _height));

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _line(AppState state, int i, int nowMs) {
    final channel = state.byId(widget.channels[i].id) ?? widget.channels[i];
    final playing = i == _at;
    final now = channel.nowAt(nowMs)?.title ?? channel.group;
    return Pressable(
      key: ValueKey('panel-${channel.id}'),
      autofocus: playing || (_at < 0 && i == 0),
      selected: playing,
      label: '${channel.name}, $now',
      scale: 1,
      glow: false,
      onTap: () => Navigator.of(context).pop(channel),
      builder: (context, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: focused ? 0.2 : (playing ? 0.1 : 0)),
          borderRadius: BorderRadius.circular(Tok.radius),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                '${channel.number ?? ''}',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(fontSize: 14, color: Tok.muted, fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w600, color: Tok.text),
                  ),
                  Text(
                    now,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, height: 1.3, color: Tok.muted),
                  ),
                ],
              ),
            ),
            if (playing) const Icon(CupertinoIcons.play_fill, size: 14, color: Tok.accent),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Material(
      color: const Color(0xEB16161A),
      child: SafeArea(
        left: false,
        child: SizedBox(
          width: math.min(370, MediaQuery.sizeOf(context).width * 0.86),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 22, 24, 8),
                  child: Text(
                    'Channels',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Tok.text),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 24),
                    itemExtent: _height,
                    itemCount: widget.channels.length,
                    itemBuilder: (_, i) => _line(state, i, nowMs),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
