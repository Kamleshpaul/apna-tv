import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/theme.dart';
import 'dialog_buttons.dart';
import 'form_field.dart';
import 'motion.dart';
import 'pressable.dart';

enum _Choice { favourite, number, hide }

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(duration: const Duration(seconds: 2), content: Text(text)));

/// What can be done with a channel besides watching it; opens when its card is held.
Future<void> showChannelMenu(BuildContext context, Channel channel) async {
  final state = AppScope.read(context);
  final number = state.byId(channel.id)?.number ?? channel.number;
  final choice = await showPop<_Choice>(
    context,
    (context) => AlertDialog(
      scrollable: true,
      title: Text(channel.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: dialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            PillButton(
              label: state.isFavourite(channel.id) ? 'Remove from favourites' : 'Add to favourites',
              icon: state.isFavourite(channel.id) ? CupertinoIcons.heart_slash : CupertinoIcons.heart,
              autofocus: true,
              onTap: () => Navigator.of(context).pop(_Choice.favourite),
            ),
            PillButton(
              label: number == null ? 'Set channel number' : 'Change channel number ($number)',
              icon: CupertinoIcons.number,
              onTap: () => Navigator.of(context).pop(_Choice.number),
            ),
            if (!state.settings.kids)
              PillButton(
                label: 'Hide this channel',
                icon: CupertinoIcons.eye_slash,
                onTap: () => Navigator.of(context).pop(_Choice.hide),
              ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case _Choice.favourite:
      final added = state.toggleFavourite(channel);
      _say(context, added ? '${channel.name} added to favourites' : '${channel.name} removed from favourites');
    case _Choice.number:
      await showNumberDialog(context, channel);
    case _Choice.hide:
      final box = context.findRenderObject();
      final place = box is RenderBox && box.hasSize ? box.localToGlobal(box.size.center(Offset.zero)) : Offset.zero;
      _say(context, '${channel.name} is hidden. Settings brings it back.');
      state.hide(channel);
      if (state.isTv) _focusNear(place);
    case null:
      break;
  }
}

/// Puts the remote on what is closest to [place], when the card it was on is gone.
void _focusNear(Offset place) => WidgetsBinding.instance.addPostFrameCallback((_) {
  final now = FocusManager.instance.primaryFocus;
  if (now != null && now is! FocusScopeNode && now.context != null && now.canRequestFocus) return;
  FocusNode? best;
  var distance = double.infinity;
  for (final node in FocusManager.instance.rootScope.descendants) {
    if (node is FocusScopeNode || node.skipTraversal || node.context == null || !node.canRequestFocus) continue;
    final d = (node.rect.center - place).distanceSquared;
    if (d < distance) (best, distance) = (node, d);
  }
  best?.requestFocus();
});

/// Lets the user give [channel] a number of their own.
Future<void> showNumberDialog(BuildContext context, Channel channel) =>
    showPop<void>(context, (_) => _NumberDialog(channel));

class _NumberDialog extends StatefulWidget {
  const _NumberDialog(this.channel);
  final Channel channel;
  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  final _text = TextEditingController();
  final _focus = arrowAwareNode('channel-number');
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _text.text = '${state.byId(widget.channel.id)?.number ?? widget.channel.number ?? ''}';
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    final number = int.tryParse(_text.text) ?? 0;
    if (number < 1) {
      setState(() => _error = 'Enter a number from 1 to 9999.');
      return;
    }
    AppScope.read(context).setNumber(widget.channel, number);
    Navigator.of(context).pop();
  }

  void _reset() {
    AppScope.read(context).setNumber(widget.channel, null);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final number = int.tryParse(_text.text);
    final holders = [
      if (number != null)
        for (final c in state.channels)
          if (c.number == number && c.id != widget.channel.id) c.name,
    ];
    return AlertDialog(
      scrollable: true,
      title: const Text('Channel number'),
      content: SizedBox(
        width: dialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.channel.name} will open when you type this number.',
              style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              focusNode: _focus,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
              style: const TextStyle(color: Tok.text, fontSize: 18),
              cursorColor: Tok.accent,
              decoration: fieldDecoration('Number'),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
            ),
            if (_error != null || holders.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _error ??
                    (holders.length == 1
                        ? '${holders.single} has this number now and will lose it.'
                        : '${holders.length} channels have this number now and will lose it.'),
                style: TextStyle(color: _error != null ? Tok.live : Tok.muted, fontSize: 14, height: 1.4),
              ),
            ],
            if (state.settings.numbers.containsKey(widget.channel.id)) ...[
              const SizedBox(height: 12),
              PillButton(label: 'Use original', icon: CupertinoIcons.arrow_counterclockwise, onTap: _reset),
            ],
          ],
        ),
      ),
      actions: [
        DialogButtons([
          PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop()),
          PillButton(label: 'Save', primary: true, onTap: _save),
        ]),
      ],
    );
  }
}
