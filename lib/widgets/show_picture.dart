import 'dart:ui' as ui show Image, ImageByteFormat, PictureRecorder;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/theme.dart';
import 'motion.dart';
import 'scroll_pace.dart';

/// The flat colour a logo stands on, and whether the logo brings that colour itself and so has no
/// edges to keep clear of.
typedef LogoGround = ({Color color, bool own});

const _clear = Color(0x1FFFFFFF);
const _paper = Color(0xFFF2F0EB);

/// Looks at the pixels of a logo that is [width] wide. One with a background of its own continues
/// in that colour. The others were drawn for a dark screen and stand on clear glass, unless they are dark themselves.
LogoGround groundOf(List<int> rgba, int width) {
  final height = rgba.length ~/ 4 ~/ width;
  final corners = [
    for (final y in [0, height - 1])
      for (final x in [0, width - 1]) (y * width + x) * 4,
  ];
  if (corners.every((i) => rgba[i + 3] > 240)) {
    int mean(int channel) => corners.fold(0, (sum, i) => sum + rgba[i + channel]) ~/ corners.length;
    return (color: Color.fromARGB(255, mean(0), mean(1), mean(2)), own: true);
  }
  var light = 0.0, seen = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3] / 255;
    light += alpha * (rgba[i] * 0.3 + rgba[i + 1] * 0.59 + rgba[i + 2] * 0.11) / 255;
    seen += alpha;
  }
  return (color: seen > 0 && light / seen < 0.22 ? _paper : _clear, own: false);
}

/// A channel's logo on a flat ground that fills the whole space; without a logo, its name.
class LogoPlate extends StatefulWidget {
  const LogoPlate(this.channel, {super.key, this.foot = 0});
  final Channel channel;

  /// Height at the bottom that something else covers.
  final double foot;

  @override
  State<LogoPlate> createState() => _LogoPlateState();
}

class _LogoPlateState extends State<LogoPlate> with WaitsForSlow {
  /// Every logo is measured once.
  static final _grounds = <String, LogoGround>{};

  /// Reading pixels back stops the drawing, so logos are measured one after the other.
  static Future<void> _turn = Future.value();
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_measure, onError: (_, _) {});

  String get _url => widget.channel.logo;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void onReady() => _look();

  @override
  void didUpdateWidget(LogoPlate old) {
    super.didUpdateWidget(old);
    if (old.channel.logo != _url) _look();
  }

  void _look() {
    _stream?.removeListener(_listener);
    _stream = null;
    if (!ready || !_url.startsWith('http') || _grounds.containsKey(_url)) return;
    _stream = ResizeImage(CachedNetworkImageProvider(_url), width: 24).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  void _measure(ImageInfo info, bool _) {
    final url = _url;
    _turn = _turn.then((_) => _read(info, url));
  }

  Future<void> _read(ImageInfo info, String url) async {
    if (!mounted || _grounds.containsKey(url)) {
      info.dispose();
      if (mounted) setState(() {});
      return;
    }
    final width = info.image.width;
    try {
      final data = await info.image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (data != null) _grounds[url] = groundOf(data.buffer.asUint8List(), width);
    } catch (_) {
      return; // stays on glass
    } finally {
      info.dispose();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ground = _grounds[_url] ?? (color: _clear, own: false);
    final size = ground.own ? 1.0 : 0.68;
    // The rest of the name is next to the picture.
    final name = Center(
      child: Text(
        widget.channel.name.trim().split(RegExp(r'\s+')).first,
        maxLines: 1,
        softWrap: false,
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -1, color: Tok.muted),
      ),
    );
    final fallback = FittedBox(fit: BoxFit.scaleDown, child: name);
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: Motion.normal,
        color: ground.color,
        // A black plate would have no edge on a black page.
        foregroundDecoration: BoxDecoration(
          border: ground.own && ground.color.computeLuminance() < 0.004 ? Border.all(color: Tok.hairline) : null,
        ),
        alignment: Alignment.center,
        padding: EdgeInsets.only(bottom: widget.foot),
        child: FractionallySizedBox(
          widthFactor: size,
          heightFactor: size,
          child: !_url.startsWith('http')
              ? fallback
              : !ready
              ? const SizedBox.shrink()
              : CachedNetworkImage(
                  imageUrl: _url,
                  fit: BoxFit.contain,
                  memCacheWidth: lite ? 280 : 480,
                  fadeInDuration: lite ? Duration.zero : Motion.normal,
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

/// The picture of what's on now, filling the space, or the channel's logo when there is none.
class ShowPicture extends StatelessWidget {
  const ShowPicture(
    this.channel, {
    super.key,
    this.upright = false,
    this.sharp = false,
    this.align = Alignment.center,
    this.foot = 0,
  });
  final Channel channel;

  /// Prefer the poster to the wide photo.
  final bool upright;

  /// Large enough to fill a screen.
  final bool sharp;
  final Alignment align;

  /// See [LogoPlate.foot].
  final double foot;

  @override
  Widget build(BuildContext context) {
    final now = channel.nowAt(DateTime.now().millisecondsSinceEpoch);
    final choice = [
      if (now != null) ...upright ? [now.poster, now.photo] : [now.photo, now.poster],
    ];
    final url = choice.firstWhere((u) => u.startsWith('http'), orElse: () => '');
    if (url.isEmpty) return LogoPlate(channel, foot: foot);
    const waiting = ColoredBox(color: _clear);
    final picture = CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      alignment: align,
      memCacheWidth: sharp ? 1280 : (upright ? (lite ? 280 : 420) : (lite ? 540 : 640)),
      fadeInDuration: lite ? Duration.zero : Motion.normal,
      placeholder: (_, _) => waiting,
      errorWidget: (_, _, _) => LogoPlate(channel, foot: foot),
    );
    return WhenSlow(waiting: waiting, child: picture);
  }
}

/// A show's picture that melts into the page below and on its left. Masks are slow, so this puts
/// them on the picture once and then only draws the result.
class MeltedPicture extends StatefulWidget {
  const MeltedPicture(this.url, {super.key});
  final String url;

  @override
  State<MeltedPicture> createState() => _MeltedPictureState();
}

class _MeltedPictureState extends State<MeltedPicture> {
  static const _box = Rect.fromLTWH(0, 0, 1280, 720);
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_melt, onError: (_, _) {});
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MeltedPicture old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _load();
  }

  void _load() {
    _stream?.removeListener(_listener);
    _stream = ResizeImage(CachedNetworkImageProvider(widget.url), width: 1280).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  Future<void> _melt(ImageInfo info, bool _) async {
    final url = widget.url;
    final size = Size(info.image.width.toDouble(), info.image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, size, _box.size);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, _box)
      ..drawImageRect(
        info.image,
        const Alignment(0, -0.9).inscribe(fitted.source, Offset.zero & size),
        _box,
        Paint()..filterQuality = FilterQuality.medium,
      );
    for (final (from, to, until) in const [
      (Alignment.bottomCenter, Alignment.topCenter, 0.6),
      (Alignment.centerLeft, Alignment.centerRight, 0.7),
    ]) {
      canvas.drawRect(
        _box,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = LinearGradient(
            begin: from,
            end: to,
            colors: const [Colors.transparent, Colors.black],
            stops: [0.02, until],
          ).createShader(_box),
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(_box.width.toInt(), _box.height.toInt());
    picture.dispose();
    info.dispose();
    if (!mounted || url != widget.url) return image.dispose();
    final old = _image;
    setState(() => _image = image);
    old?.dispose();
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RawImage(image: _image, fit: BoxFit.cover, alignment: Alignment.topRight, filterQuality: FilterQuality.medium);
}
