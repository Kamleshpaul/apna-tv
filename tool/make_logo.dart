// Draws the launcher icon, the TV banner and the pictures in assets/ from lib/ui/logo.dart.
//
//   flutter test tool/make_logo.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/theme/theme.dart';
import 'package:my_tv/widgets/logo.dart';

const _res = 'android/app/src/main/res';

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _group(double x, double y, double scale, String paths) =>
    '    <group\n        android:translateX="$x"\n        android:translateY="$y"\n'
    '        android:scaleX="$scale"\n        android:scaleY="$scale">\n$paths    </group>\n';

String _stroke(String data, double width, Color color) =>
    '        <path\n            android:pathData="$data"\n            android:strokeColor="${_hex(color)}"\n'
    '            android:strokeWidth="$width"\n            android:strokeLineCap="round"\n'
    '            android:strokeLineJoin="round" />\n';

String get _mark {
  final s = Logo.screen;
  const r = Logo.screenRadius;
  return '        <path\n            android:pathData="M${s.left + r},${s.top} H${s.right - r} A$r,$r 0,0 1,${s.right} ${s.top + r} '
      'V${s.bottom - r} A$r,$r 0,0 1,${s.right - r} ${s.bottom} H${s.left + r} A$r,$r 0,0 1,${s.left} ${s.bottom - r} '
      'V${s.top + r} A$r,$r 0,0 1,${s.left + r} ${s.top} Z">\n'
      '            <aapt:attr name="android:fillColor">\n                <gradient\n                    android:type="linear"\n'
      '                    android:startX="${s.left}"\n                    android:startY="${s.top}"\n'
      '                    android:endX="${s.right}"\n                    android:endY="${s.bottom}"\n'
      '                    android:startColor="${_hex(Logo.light)}"\n                    android:endColor="${_hex(Logo.deep)}" />\n'
      '            </aapt:attr>\n        </path>\n'
      '${_stroke(Logo.stand, Logo.standWidth, Logo.deep)}'
      '${[for (final l in Logo.letter) _stroke(l, Logo.letterWidth, Logo.ink)].join()}';
}

void _vector(String name, int w, int h, String body) => File('$_res/drawable/$name.xml').writeAsStringSync(
  '<?xml version="1.0" encoding="utf-8"?>\n<!-- Made by tool/make_logo.dart. -->\n'
  '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n    xmlns:aapt="http://schemas.android.com/aapt"\n'
  '    android:width="${w}dp"\n    android:height="${h}dp"\n    android:viewportWidth="$w"\n    android:viewportHeight="$h">\n'
  '$body</vector>\n',
);

Future<void> _png(String file, double w, double h, void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final image = await recorder.endRecording().toImage(w.round(), h.round());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File(file).writeAsBytesSync(bytes!.buffer.asUint8List());
}

/// Where the mark and the name go on a banner [w] wide (16:9).
({double mark, Offset markAt, double word, Offset wordAt}) _banner(double w) {
  final mark = w * 0.3, word = w * 0.46, gap = w * 0.05;
  final left = (w - mark - gap - word) / 2, middle = w * 9 / 32;
  return (
    mark: mark,
    markAt: Offset(left, middle - mark / 2),
    word: word,
    // The p hangs below the line, so the capitals are what is centred.
    wordAt: Offset(left + mark + gap, middle - word * (70 + Logo.wordWidth) / (400 + Logo.wordWidth) / 2),
  );
}

void main() {
  test('logo files', () async {
    // Launchers cut the icon to a circle of 66 in the middle of 108.
    _vector('ic_launcher_foreground', 108, 108, _group(54 - 27.5, 54 - 28, 0.55, _mark));
    final b = _banner(320);
    final k = b.word / (400 + Logo.wordWidth);
    _vector(
      'banner', 320, 180,
      '    <path\n        android:fillColor="${_hex(Tok.bg)}"\n        android:pathData="M0,0h320v180h-320z" />\n'
      '${_group(b.markAt.dx, b.markAt.dy, b.mark / 100, _mark)}'
      '${_group(b.wordAt.dx + k * Logo.wordWidth / 2, b.wordAt.dy + k * Logo.wordWidth / 2, k, [for (final s in Logo.word) _stroke(s, Logo.wordWidth, Tok.text)].join())}',
    );

    void icon(Canvas c, double size) {
      c.drawRRect(RRect.fromRectAndRadius(Offset.zero & Size.square(size), Radius.circular(size * 0.22)), Paint()..color = Tok.bg);
      c.translate(size * 0.13, size * 0.125);
      Logo.paintMark(c, size * 0.74);
    }

    for (final (name, size) in [('mdpi', 48.0), ('hdpi', 72.0), ('xhdpi', 96.0), ('xxhdpi', 144.0), ('xxxhdpi', 192.0)]) {
      await _png('$_res/mipmap-$name/ic_launcher.png', size, size, (c) => icon(c, size));
    }
    await _png('assets/icon_1024.png', 1024, 1024, (c) => icon(c, 1024));
    await _png('assets/banner_1280.png', 1280, 720, (c) {
      final b = _banner(1280);
      c.drawColor(Tok.bg, BlendMode.src);
      c.save();
      c.translate(b.markAt.dx, b.markAt.dy);
      Logo.paintMark(c, b.mark);
      c.restore();
      c.translate(b.wordAt.dx, b.wordAt.dy);
      Logo.paintWord(c, b.word, Tok.text);
    });
  });
}
