import 'package:flutter/material.dart';

abstract final class Tok {
  static const bg = Color(0xFF0B0E11);
  static const surface = Color(0xFF161B20);
  static const surfaceHigh = Color(0xFF242C33);
  static const text = Color(0xFFF4F6F6);
  static const muted = Color(0xFFA3AEB4);
  static const accent = Color(0xFFF6B546);
  static const accentDeep = Color(0xFFF09A2E);
  static const onAccent = Color(0xFF1C1200);
  static const live = Color(0xFFFF5A5F);
  static const radius = 16.0;

  static const accentFill = LinearGradient(
    begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFFCB66), accentDeep]);

  /// Side gutter; televisions need room for overscan.
  static double gutter(bool isTv) => isTv ? 48 : 18;

  static const _hues = [204.0, 222.0, 246.0, 270.0, 292.0, 322.0, 346.0, 12.0, 26.0, 158.0, 176.0, 190.0];

  /// Every channel keeps its own colour, worked out from its name.
  static HSLColor _hue(String name) {
    var h = 7;
    for (final unit in name.codeUnits) {
      h = (h * 31 + unit) & 0x3fffffff;
    }
    return HSLColor.fromAHSL(1, _hues[h % _hues.length], 0.48, 0.32);
  }

  static Color tint(String name) => _hue(name).toColor();

  static LinearGradient tile(String name, {bool lit = false}) {
    final base = _hue(name);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        base.withLightness(lit ? 0.42 : 0.31).toColor(),
        base.withHue((base.hue + 26) % 360).withLightness(lit ? 0.24 : 0.16).toColor(),
      ],
    );
  }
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
      backgroundColor: Tok.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Tok.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Tok.surfaceHigh,
      contentTextStyle: const TextStyle(color: Tok.text, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
