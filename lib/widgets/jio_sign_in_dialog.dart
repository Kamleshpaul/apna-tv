import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../providers/app_state.dart';
import '../services/jio/jio_client.dart';
import '../theme/theme.dart';
import 'dialog_buttons.dart';
import 'form_field.dart';
import 'motion.dart';
import 'pressable.dart';

/// Signs in to JioTV with a mobile number and the code Jio texts to it.
Future<void> showJioSignIn(BuildContext context) =>
    showPop<void>(context, (_) => const _JioSignInDialog(), dismissible: false);

enum _Step { phone, code, deviceLimit }

class _JioSignInDialog extends StatefulWidget {
  const _JioSignInDialog();
  @override
  State<_JioSignInDialog> createState() => _JioSignInDialogState();
}

class _JioSignInDialogState extends State<_JioSignInDialog> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _phoneFocus = arrowAwareNode('jio-phone');
  final _codeFocus = arrowAwareNode('jio-code');
  final _signOutOthersFocus = FocusNode(debugLabel: 'jio-sign-out-others');
  var _step = _Step.phone;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus(_phoneFocus);
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    _signOutOthersFocus.dispose();
    super.dispose();
  }

  void _focus(FocusNode node) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && node.context != null) node.requestFocus();
  });

  void _goTo(_Step step) {
    setState(() {
      _step = step;
      _error = null;
    });
    _focus(switch (step) {
      _Step.phone => _phoneFocus,
      _Step.code => _codeFocus,
      _Step.deviceLimit => _signOutOthersFocus,
    });
  }

  /// Runs one request at a time and shows what went wrong.
  Future<void> _run(Future<void> Function(JioClient jio) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(AppScope.read(context).jio!);
    } on JioError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    if (_phone.text.length != 10) {
      setState(() => _error = 'Enter your 10-digit Jio number.');
      return;
    }
    await _run((jio) async {
      await jio.sendCode(_phone.text);
      if (!mounted) return;
      _code.clear();
      _goTo(_Step.code);
    });
  }

  Future<void> _verify() async {
    if (_code.text.length != 6) {
      setState(() => _error = 'Enter the 6-digit code from the SMS.');
      return;
    }
    await _run((jio) async {
      final done = await jio.verifyCode(_phone.text, _code.text);
      done ? _finish() : _limitReached();
    });
  }

  void _limitReached() {
    if (mounted) _goTo(_Step.deviceLimit);
  }

  Future<void> _signOutOthers() => _run((jio) async {
    await jio.signOutOthers();
    _finish();
  });

  void _finish() {
    if (!mounted) return;
    AppScope.read(context).jioSignInFinished();
    Navigator.of(context).pop();
  }

  Widget _field(TextEditingController controller, FocusNode node, String label, int digits, VoidCallback submit) =>
      TextField(
        key: ValueKey(label),
        controller: controller,
        focusNode: node,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        autofillHints: [digits == 6 ? AutofillHints.oneTimeCode : AutofillHints.telephoneNumberNational],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
        style: const TextStyle(color: Tok.text, fontSize: 18),
        cursorColor: Tok.accent,
        decoration: fieldDecoration(label).copyWith(prefixText: digits == 10 ? '+91 ' : null),
        onSubmitted: (_) => submit(),
      );

  @override
  Widget build(BuildContext context) {
    final (title, message, action, onTap) = switch (_step) {
      _Step.phone => (
        'Sign in to JioTV',
        'Jio will text you a code. Your number is only sent to Jio.',
        'Send code',
        _sendCode,
      ),
      _Step.code => ('Enter the code', 'Jio sent a 6-digit code to +91 ${_phone.text}.', 'Sign in', _verify),
      _Step.deviceLimit => (
        'Too many devices',
        'Your Jio account is signed in on too many devices. To use it here, JioTV has to sign out all the others.',
        'Sign out other devices',
        _signOutOthers,
      ),
    };
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SizedBox(
        width: dialogWidth(context),
        child: AnimatedSize(
          duration: Motion.normal,
          curve: Motion.curve,
          alignment: Alignment.topCenter,
          child: Entrance(
            key: ValueKey(_step), // the next step slides in
            offset: const Offset(40, 0),
            enabled: _step != _Step.phone,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message, style: const TextStyle(color: Tok.muted, fontSize: 15, height: 1.4)),
                if (_step != _Step.deviceLimit) const SizedBox(height: 16),
                if (_step == _Step.phone) _field(_phone, _phoneFocus, 'Jio mobile number', 10, _sendCode),
                if (_step == _Step.code) ...[
                  _field(_code, _codeFocus, '6-digit code', 6, _verify),
                  const SizedBox(height: 12),
                  PillButton(label: 'Change number', onTap: () => _busy ? null : _goTo(_Step.phone)),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Entrance(
                    key: ValueKey(_error),
                    offset: const Offset(-12, 0),
                    child: Text(_error!, style: const TextStyle(color: Tok.live, fontSize: 14)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        DialogButtons([
          PillButton(label: 'Cancel', onTap: () => Navigator.of(context).pop()),
          PillButton(
            label: _busy ? 'Please wait...' : action,
            primary: true,
            focusNode: _signOutOthersFocus,
            onTap: onTap,
          ),
        ]),
      ],
    );
  }
}
