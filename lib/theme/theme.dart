import 'package:flutter/material.dart';

/// The room the television's menu takes at the top of a page.
const tvMenuHeight = 82.0;

/// Set at start on televisions, whose graphics chips are weak: the same look, drawn with less work.
/// Nothing that covers the screen moves or fades, and light, shadows and masks are left out or
/// painted once and kept.
bool lite = false;

abstract final class Tok {
  static const bg = Color(0xFF000000);
  static const surface = Color(0xFF141417);
  static const surfaceHigh = Color(0xFF26262B);
  static const text = Color(0xFFF4F6F6);
  static const muted = Color(0xB8EBEBF5);
  static const hairline = Color(0x1FFFFFFF);
  static const accent = Color(0xFFF6B546);
  static const onAccent = Color(0xFF1C1200);
  static const live = Color(0xFFFF5A5F);
  static const on = Color(0xFF30D158);

  /// Buttons are round at both ends.
  static const capsule = 100.0;

  /// Lines of a list that can be chosen.
  static const radius = 16.0;

  /// Sheets of glass and dialogs.
  static const panelRadius = 30.0;

  /// Pictures are cut like the icons on a phone.
  static const pictureRadius = 20.0;

  /// The outline of everything: corners that flow into the sides instead of starting at a point.
  static OutlinedBorder shape(double radius, {BorderSide side = BorderSide.none}) => radius >= 50
      ? StadiumBorder(side: side)
      : lite
      ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: side)
      : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius), side: side);

  /// What is chosen or most important is white, with black on it.
  static const fill = Colors.white;
  static const onFill = Color(0xFF0A0A0C);

  /// Side gutter; televisions need room for overscan.
  static double gutter(bool isTv) => isTv ? 48 : 18;
}

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Tok.accent,
    brightness: Brightness.dark,
  ).copyWith(surface: Tok.bg, onSurface: Tok.text, primary: Tok.accent, onPrimary: Tok.onAccent);
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: Tok.bg,
    splashFactory: NoSplash.splashFactory,
    dialogTheme: DialogThemeData(
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      backgroundColor: const Color(0xF0222228),
      surfaceTintColor: Colors.transparent,
      shape: Tok.shape(Tok.panelRadius, side: BorderSide(color: Colors.white.withValues(alpha: 0.22))),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xF0222228),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Tok.panelRadius))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Tok.surfaceHigh,
      contentTextStyle: const TextStyle(color: Tok.text, fontSize: 14),
      shape: const StadiumBorder(),
    ),
  );
}
