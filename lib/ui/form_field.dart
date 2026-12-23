import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Up and Down leave the field, so a remote can't get stuck in it.
FocusNode arrowAwareNode(String label) {
  final node = FocusNode(debugLabel: label);
  node.onKeyEvent = (n, e) {
    if (e is KeyDownEvent || e is KeyRepeatEvent) {
      if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
        n.focusInDirection(TraversalDirection.up);
        return KeyEventResult.handled;
      }
      if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
        n.focusInDirection(TraversalDirection.down);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  };
  return node;
}

/// The look shared by the app's text fields.
InputDecoration fieldDecoration(String? label, {String? hint}) =>
    InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Tok.muted),
      hintText: hint,
      hintStyle: const TextStyle(color: Tok.muted),
      filled: true,
      fillColor: Tok.surface,
      constraints: const BoxConstraints(minHeight: 52),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Tok.accent, width: 2),
      ),
    );
