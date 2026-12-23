import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/theme.dart';
import 'dialog_buttons.dart';
import 'form_field.dart';
import 'motion.dart';
import 'pressable.dart';

/// Asks for four digits. [check] looks at them and returns what is wrong, or null to close the
/// dialog with them.
Future<String?> askCode(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool secret = false,
  required Future<String?> Function(String code) check,
}) => showPop<String>(
  context,
  (_) => _CodeDialog(title: title, text: text, action: action, secret: secret, check: check),
);

/// Lets the user in when they know [pin].
Future<bool> askPin(BuildContext context, String pin) async =>
    await askCode(
      context,
      title: 'Enter PIN',
      text: 'Kids mode is turned off with the PIN it was turned on with.',
      action: 'Turn off',
      secret: true,
      check: (code) async => code == pin ? null : 'That is not the PIN.',
    ) !=
    null;

class _CodeDialog extends StatefulWidget {
  const _CodeDialog({
    required this.title,
    required this.text,
    required this.action,
    required this.secret,
    required this.check,
  });
  final String title;
  final String text;
  final String action;
  final bool secret;
  final Future<String?> Function(String code) check;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _text = TextEditingController();
  final _focus = arrowAwareNode('code');
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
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

  Future<void> _submit() async {
    if (_busy) return;
    final code = _text.text;
    if (code.length != 4) return setState(() => _error = 'Enter 4 digits.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final wrong = await widget.check(code);
    if (!mounted) return;
    if (wrong == null) return Navigator.of(context).pop(code);
    setState(() {
      _busy = false;
      _error = wrong;
      _text.clear();
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SizedBox(
      width: dialogWidth(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.text, style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4)),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            focusNode: _focus,
            obscureText: widget.secret,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
            style: const TextStyle(color: Tok.text, fontSize: 22, letterSpacing: 8),
            cursorColor: Tok.accent,
            decoration: fieldDecoration(null, hint: '4 digits'),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Tok.live, fontSize: 14, height: 1.4)),
          ],
        ],
      ),
    ),
    actions: [
      DialogButtons([
        PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop()),
        PillButton(label: _busy ? 'Looking...' : widget.action, primary: true, onTap: _submit),
      ]),
    ],
  );
}
