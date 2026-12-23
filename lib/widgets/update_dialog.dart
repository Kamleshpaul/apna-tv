import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../services/net.dart';
import '../services/updater.dart';
import '../theme/theme.dart';
import 'dialog_buttons.dart';
import 'motion.dart';
import 'pressable.dart';

/// Offers [update], and downloads it when the user wants it.
Future<void> showUpdateDialog(BuildContext context, Updater updater, AppUpdate update) =>
    showPop<void>(context, (_) => _UpdateDialog(updater, update), dismissible: false);

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(this.updater, this.update);
  final Updater updater;
  final AppUpdate update;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  /// How much is downloaded; null while nothing is going on.
  double? _progress;
  String? _error;

  Future<void> _install() async {
    setState(() {
      _progress = 0;
      _error = null;
    });
    String? error;
    try {
      await widget.updater.install(widget.update, (p) {
        if (mounted) setState(() => _progress = p);
      });
    } on PlatformException catch (e) {
      error = e.message;
    } catch (e) {
      error = 'The update was not downloaded: ${Net.describe(e)}.';
    }
    if (mounted) {
      setState(() {
        _progress = null;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    final megabytes = (widget.update.size / 1000000).round();
    return PopScope(
      canPop: progress == null,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Update available'),
        content: SizedBox(
          width: dialogWidth(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(switch (progress) {
                null => 'Apna TV ${widget.update.version} is ready to install ($megabytes MB).',
                < 1 => 'Downloading… ${(progress * 100).round()}%',
                _ => 'Android will now ask you to install it.',
              }, style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4)),
              if (progress != null) ...[const SizedBox(height: 14), ProgressLine(progress)],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Tok.live, fontSize: 14, height: 1.4)),
              ],
            ],
          ),
        ),
        actions: [
          if (progress == null)
            DialogButtons([
              PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop()),
              PillButton(
                label: _error == null ? 'Update' : 'Try again',
                primary: true,
                autofocus: true,
                onTap: _install,
              ),
            ]),
        ],
      ),
    );
  }
}
