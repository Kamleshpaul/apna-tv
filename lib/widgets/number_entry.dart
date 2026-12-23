import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../providers/app_state.dart';
import '../theme/theme.dart';
import 'channel_card.dart';

final digitKeys = <LogicalKeyboardKey, String>{
  LogicalKeyboardKey.digit0: '0',
  LogicalKeyboardKey.digit1: '1',
  LogicalKeyboardKey.digit2: '2',
  LogicalKeyboardKey.digit3: '3',
  LogicalKeyboardKey.digit4: '4',
  LogicalKeyboardKey.digit5: '5',
  LogicalKeyboardKey.digit6: '6',
  LogicalKeyboardKey.digit7: '7',
  LogicalKeyboardKey.digit8: '8',
  LogicalKeyboardKey.digit9: '9',
  LogicalKeyboardKey.numpad0: '0',
  LogicalKeyboardKey.numpad1: '1',
  LogicalKeyboardKey.numpad2: '2',
  LogicalKeyboardKey.numpad3: '3',
  LogicalKeyboardKey.numpad4: '4',
  LogicalKeyboardKey.numpad5: '5',
  LogicalKeyboardKey.numpad6: '6',
  LogicalKeyboardKey.numpad7: '7',
  LogicalKeyboardKey.numpad8: '8',
  LogicalKeyboardKey.numpad9: '9',
};

/// Opens a channel by the number typed on the remote, on any page of [child].
class NumberEntry extends StatefulWidget {
  const NumberEntry({super.key, required this.child});
  final Widget child;
  @override
  State<NumberEntry> createState() => _NumberEntryState();
}

class _NumberEntryState extends State<NumberEntry> {
  String _digits = '';

  /// Stays a moment longer when there is no such channel.
  bool _missing = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _timer?.cancel();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    final digit = digitKeys[event.logicalKey];
    if (digit == null || event is! KeyDownEvent || !_listening) return false;
    if (_missing) _digits = '';
    if (_digits.length >= 4) return true;
    setState(() {
      _digits += digit;
      _missing = false;
    });
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1500), _open);
    return true;
  }

  /// The player and dialogs have their own use for digits, and so have text fields.
  bool get _listening {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus == null ||
        (focus.widget is! EditableText && focus.findAncestorWidgetOfExactType<EditableText>() == null);
  }

  void _open() {
    if (!mounted) return;
    final number = int.parse(_digits);
    final channels = AppScope.read(context).channels;
    final found = channels.where((c) => c.number == number).firstOrNull;
    setState(() {
      _missing = found == null;
      if (found != null) _digits = '';
    });
    if (found == null) {
      _timer = Timer(const Duration(seconds: 2), () => setState(() => _digits = ''));
    } else if (_listening) {
      openPlayer(context, found, channels);
    }
  }

  @override
  Widget build(BuildContext context) {
    final number = int.tryParse(_digits);
    final name = number == null
        ? null
        : AppScope.of(context).channels.where((c) => c.number == number).firstOrNull?.name;
    return Stack(
      children: [
        widget.child,
        if (_digits.isNotEmpty)
          Positioned(
            top: 24 + MediaQuery.paddingOf(context).top,
            right: Tok.gutter(AppScope.of(context).isTv),
            child: Container(
              key: const ValueKey('number-entry'),
              constraints: const BoxConstraints(maxWidth: 320),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: ShapeDecoration(
                color: const Color(0xF2222228),
                shape: Tok.shape(24, side: BorderSide(color: Colors.white.withValues(alpha: 0.3))),
              ),
              child: DefaultTextStyle(
                style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Tok.text),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_digits, style: const TextStyle(fontSize: 28, height: 1.15, fontWeight: FontWeight.w700)),
                    if (_missing || name != null)
                      Text(
                        _missing ? 'No channel $_digits' : name!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, color: Tok.muted),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
