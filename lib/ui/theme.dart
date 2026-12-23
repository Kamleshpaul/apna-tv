import 'package:flutter/material.dart';

/// The room the television's menu takes at the top of a page.
const tvMenuHeight = 82.0;

abstract final class Tok {
  static const bg = Color(0xFF000000);
  static const surface = Color(0xFF141417);
  static const surfaceHigh = Color(0xFF26262B);
  static const text = Color(0xFFF4F6F6);
  static const muted = Color(0xFFAEB1B8);
  static const hairline = Color(0xFF26262A);
  static const accent = Color(0xFFF6B546);
  static const onAccent = Color(0xFF1C1200);
  static const live = Color(0xFFFF5A5F);
  /// Buttons and whatever else can be chosen.
  static const radius = 8.0;

  /// Sheets of glass and dialogs, which hold buttons 6 from their edge.
  static const panelRadius = 14.0;

  /// Pictures have nearly square corners, like a screen.
  static const pictureRadius = 4.0;

  /// What is chosen or most important is white, with black on it.
  static const fill = Colors.white;
  static const onFill = Color(0xFF0A0A0C);

  /// Side gutter; televisions need room for overscan.
  static double gutter(bool isTv) => isTv ? 48 : 18;
}

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: Tok.accent, brightness: Brightness.dark).copyWith(
    surface: Tok.bg,
    onSurface: Tok.text,
    primary: Tok.accent,
    onPrimary: Tok.onAccent,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: Tok.bg,
    splashFactory: NoSplash.splashFactory,
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xF21C1C21),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Tok.panelRadius),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Tok.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Tok.panelRadius))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Tok.surfaceHigh,
      contentTextStyle: const TextStyle(color: Tok.text, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tok.radius)),
    ),
  );
}
