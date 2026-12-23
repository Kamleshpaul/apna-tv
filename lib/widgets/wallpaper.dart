import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/theme.dart';

/// Address of the picture whose colours fill the background; empty for the app's own colours.
final wallpaper = ValueNotifier<String>('');

/// Colours the background after what is on [channel] now.
void wallpaperOf(Channel channel) {
  final now = channel.nowAt(DateTime.now().millisecondsSinceEpoch);
  wallpaper.value = now == null ? '' : (now.poster.isEmpty ? now.photo : now.poster);
}

/// The background of the app: the show's picture, blurred until only its colours are left. It is
/// blurred once and small, so that drawing it costs nothing.
class Wallpaper extends StatefulWidget {
  const Wallpaper({super.key});

  @override
  State<Wallpaper> createState() => _WallpaperState();
}

class _WallpaperState extends State<Wallpaper> {
  static final _done = <String, ui.Image>{};
  Timer? _wait;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_blur, onError: (_, _) {});
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    wallpaper.addListener(_changed);
    _load();
  }

  /// A remote may be passing over many cards; only where it rests counts.
  void _changed() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 260), _load);
  }

  void _load() {
    _stream?.removeListener(_listener);
    _stream = null;
    final url = wallpaper.value;
    if (_done[url] case final image?) return setState(() => _image = image);
    if (!url.startsWith('http')) return setState(() => _image = null);
    _stream = ResizeImage(CachedNetworkImageProvider(url), width: 60).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  Future<void> _blur(ImageInfo info, bool _) async {
    final url = wallpaper.value;
    const box = Rect.fromLTWH(0, 0, 72, 72);
    final recorder = ui.PictureRecorder();
    Canvas(recorder, box).drawImageRect(
      info.image,
      Offset.zero & Size(info.image.width.toDouble(), info.image.height.toDouble()),
      box,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = ColorFilter.saturation(1.6)
        ..imageFilter = ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9, tileMode: TileMode.mirror),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(72, 72);
    picture.dispose();
    info.dispose();
    if (_done.length > 40) _done.clear();
    _done[url] = image;
    if (mounted && url == wallpaper.value) setState(() => _image = image);
  }

  @override
  void dispose() {
    wallpaper.removeListener(_changed);
    _wait?.cancel();
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedSwitcher(
      duration: lite ? Duration.zero : const Duration(milliseconds: 900),
      layoutBuilder: (child, old) => Stack(fit: StackFit.expand, children: [...old, ?child]),
      child: CustomPaint(key: ValueKey(_image), painter: _WallpaperPainter(_image), size: Size.infinite),
    ),
  );
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter(this.image);
  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    if (image case final image?) {
      canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        box,
        Paint()
          ..filterQuality = FilterQuality.medium
          // White text has to stay readable on the brightest of shows.
          ..colorFilter = const ColorFilter.mode(Color(0x80000000), BlendMode.srcATop),
      );
      return;
    }
    if (lite) {
      // Three lights over the whole screen are too much for every frame.
      const small = Size(320, 180);
      _kept ??= () {
        final recorder = ui.PictureRecorder();
        _lights(Canvas(recorder), small);
        return recorder.endRecording().toImageSync(320, 180);
      }();
      canvas.drawImageRect(_kept!, Offset.zero & small, box, Paint()..filterQuality = FilterQuality.medium);
      return;
    }
    _lights(canvas, size);
  }

  static ui.Image? _kept;

  static void _lights(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawRect(box, Paint()..color = const Color(0xFF08080C));
    void light(Alignment at, double reach, Color color) {
      final circle = Rect.fromCircle(center: at.withinRect(box), radius: size.longestSide * reach);
      canvas.drawRect(
        box,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color,
              color.withValues(alpha: color.a * 0.4),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.5, 1],
          ).createShader(circle),
      );
    }

    light(const Alignment(0.9, -0.8), 0.55, const Color(0xE61D6A8C));
    light(const Alignment(-1, 0.25), 0.5, const Color(0xE6552A7C));
    light(const Alignment(1, 1), 0.45, const Color(0xCC7A2A3C));
  }

  @override
  bool shouldRepaint(_WallpaperPainter old) => old.image != image;
}
