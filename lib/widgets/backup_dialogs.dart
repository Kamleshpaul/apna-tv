import 'dart:async';

import 'package:flutter/material.dart';

import '../providers/app_state.dart';
import '../services/transfer.dart';
import '../theme/theme.dart';
import 'code_dialog.dart';
import 'dialog_buttons.dart';
import 'motion.dart';
import 'pressable.dart';

/// Shows a code and hands this device's backup to the one that enters it.
Future<void> showSendBackup(BuildContext context) =>
    showPop<void>(context, (_) => const _SendDialog(), dismissible: false);

/// Asks for the code another device shows and takes over its backup. Returns true when it worked.
Future<bool> showReceiveBackup(BuildContext context) async {
  final state = AppScope.read(context);
  final code = await askCode(
    context,
    title: 'Get from another device',
    text:
        'On the other device open Settings and choose "Send to another device". Enter the code it shows. '
        'Both have to be on the same Wi-Fi. Your favourites, numbers and settings here will be replaced.',
    action: 'Get',
    check: (code) async {
      final backup = await receiveBackup(code);
      if (backup == null) return 'No device with this code was found.';
      try {
        unawaited(state.restore(backup));
        return null;
      } catch (_) {
        return 'The other device sent something unreadable.';
      }
    },
  );
  return code != null;
}

class _SendDialog extends StatefulWidget {
  const _SendDialog();
  @override
  State<_SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends State<_SendDialog> {
  BackupSender? _sender;
  bool _sent = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final backup = AppScope.read(context).settings.toBackup();
    try {
      final sender = await BackupSender.start(backup);
      if (!mounted) return unawaited(sender.stop());
      setState(() => _sender = sender);
      await sender.sent;
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    unawaited(_sender?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(_sent ? 'Sent' : 'Send to another device'),
    content: SizedBox(
      width: dialogWidth(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _failed
                ? 'This device could not be opened for others. Is it on Wi-Fi?'
                : _sent
                ? 'The other device has your favourites, numbers and settings now.'
                : 'On the other device open Settings, choose "Get from another device" and enter this code. '
                      'Both have to be on the same Wi-Fi.',
            style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4),
          ),
          if (!_sent && !_failed) ...[
            const SizedBox(height: 18),
            Text(
              _sender?.code ?? '····',
              key: const ValueKey('send-code'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Tok.text, fontSize: 46, fontWeight: FontWeight.w700, letterSpacing: 12),
            ),
          ],
        ],
      ),
    ),
    actions: [
      DialogButtons([
        PillButton(
          label: _sent || _failed ? 'Done' : 'Cancel',
          primary: _sent,
          autofocus: true,
          onTap: () => Navigator.of(context).pop(),
        ),
      ]),
    ],
  );
}
