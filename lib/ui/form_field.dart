import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Up and Down leave the field, so a remote can't get stuck in it.
FocusNode arrowAwareNode(String label) {
  final node = FocusNode(debugLabel: label);
  node.onKeyEvent = (n, e) {
    if (e is KeyDownEvent || e is KeyRepeatEvent) {
      if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
        // At the top of a page the key goes on to the page, which moves to the menu.
        return n.focusInDirection(TraversalDirection.up) ? KeyEventResult.handled : KeyEventResult.ignored;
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
      fillColor: Colors.white.withValues(alpha: 0.1),
      constraints: const BoxConstraints(minHeight: 52),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Tok.radius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Tok.radius),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Tok.radius),
        borderSide: const BorderSide(color: Colors.white, width: 2),
      ),
    );
