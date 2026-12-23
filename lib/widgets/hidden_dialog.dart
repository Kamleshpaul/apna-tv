import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import 'dialog_buttons.dart';
import 'motion.dart';
import 'pressable.dart';

/// The channels that are left out; pressing one brings it back.
Future<void> showHiddenChannels(BuildContext context) => showPop<void>(context, (_) => const _HiddenDialog());

class _HiddenDialog extends StatelessWidget {
  const _HiddenDialog();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final channels = <(Channel, String)>[
      for (final c in state.hiddenChannels) (c, 'Hidden by you'),
      for (final c in state.brokenChannels) (c, "Didn't play"),
    ];
    return AlertDialog(
      title: const Text('Hidden channels'),
      content: SizedBox(
        width: dialogWidth(context),
        height: channels.isEmpty ? null : MediaQuery.sizeOf(context).height * 0.5,
        child: channels.isEmpty
            ? const Text('No channel is hidden.', style: TextStyle(color: Tok.muted, fontSize: 15))
            : ListView.builder(
                itemCount: channels.length,
                itemExtent: 60,
                itemBuilder: (_, i) {
                  final (channel, why) = channels[i];
                  return Pressable(
                    label: 'Show ${channel.name} again',
                    scale: 1,
                    glow: false,
                    onTap: () => state.showAgain([channel.id]),
                    builder: (context, focused) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  channel.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Tok.text),
                                ),
                                Text(why, style: const TextStyle(fontSize: 12.5, color: Tok.muted)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Icon(CupertinoIcons.eye, size: 20, color: Tok.text),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
      actions: [
        DialogButtons([
          if (channels.length > 1)
            PillButton(label: 'Show all', onTap: () => state.showAgain([for (final (c, _) in channels) c.id])),
          PillButton(label: 'Done', primary: true, autofocus: true, onTap: () => Navigator.of(context).pop()),
        ]),
      ],
    );
  }
}
