import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';

import '../models/models.dart';
import 'tv_player.dart' show PlayerCall, TvPlayerController;

/// Windows' counterpart of Android's TvPlayerPlatformView: the same calls and states, played by mpv.
class MpvPlayerView extends StatefulWidget {
  const MpvPlayerView({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  State<MpvPlayerView> createState() => _MpvPlayerViewState();
}

class _MpvPlayerViewState extends State<MpvPlayerView> {
  final _player = Player();
  late final _video = VideoController(_player);
  late final PlayerCall _call = _handle; // one object, so that it can be told apart when detaching
  late final List<StreamSubscription<Object?>> _watching;

  Map<Object?, Object?>? _opened;
  String _quality = Quality.auto.name;
  String? _error;
  bool _wantsPlay = false;
  bool _started = false;
  Timer? _patience;

  @override
  void initState() {
    super.initState();
    final now = _player.stream;
    _watching = [
      now.playing.listen(_report),
      now.buffering.listen(_report),
      now.width.listen(_report),
      now.height.listen(_report),
      now.tracks.listen(_report),
      now.track.listen(_report),
      now.position.listen((at) {
        if (_started || at == Duration.zero || _opened == null) return;
        _started = true;
        _patience?.cancel();
        _report();
      }),
      now.completed.listen((ended) {
        if (ended && _opened != null) _fail("This channel isn't available right now.");
      }),
      // mpv also reports small faults it gets over by itself; only this one means there is no channel.
      now.error.listen((text) {
        debugPrint('mpv: $text');
        if (!_started && text.startsWith('Failed to open')) _fail("This channel isn't available right now.");
      }),
    ];
    widget.controller.attachPlayer(_call);
  }

  @override
  void didUpdateWidget(MpvPlayerView old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.detachPlayer(_call);
    widget.controller.attachPlayer(_call);
  }

  @override
  void dispose() {
    widget.controller.detachPlayer(_call);
    _patience?.cancel();
    for (final s in _watching) {
      unawaited(s.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _handle(String method, [Object? arguments]) async {
    if (!mounted) return;
    final given = arguments is Map ? arguments : const <Object?, Object?>{};
    switch (method) {
      case 'open':
        await _open(given);
      case 'play':
        _wantsPlay = true;
        await _player.play();
      case 'pause':
        _wantsPlay = false;
        await _player.pause();
      case 'stop' || 'dispose':
        _opened = null;
        _error = null;
        _patience?.cancel();
        await _player.stop();
      case 'retry':
        if (_opened case final opened?) await _open(opened);
      case 'setQuality':
        final quality = '${given['quality']}';
        if (quality == _quality) break;
        _quality = quality;
        if (_opened case final opened? when _error == null) await _open({...opened, 'quality': quality});
      case 'selectAudio':
        final tracks = _audio;
        if (given['index'] case final int i when i >= 0 && i < tracks.length) await _player.setAudioTrack(tracks[i]);
      case 'setCaptions':
        final captions = _captions;
        await _player.setSubtitleTrack(
          given['on'] == true && captions.isNotEmpty ? captions.first : SubtitleTrack.no(),
        );
    }
    _report();
  }

  Future<void> _open(Map<Object?, Object?> channel) async {
    _opened = channel;
    _quality = '${channel['quality'] ?? _quality}';
    _error = null;
    _started = false;
    _wantsPlay = true;
    _patience?.cancel();
    if ('${channel['licenseUrl'] ?? ''}'.isNotEmpty) {
      return _fail('This channel is copy-protected and only plays in the Android app.');
    }
    _patience = Timer(
      const Duration(seconds: 30),
      () => _fail("This channel isn't answering. Try again, or go to the next one."),
    );
    _report();
    if (_player.platform case final NativePlayer mpv) {
      await mpv.setProperty('hls-bitrate', switch (_quality) {
        'low' => 'min',
        'medium' => '2500000',
        _ => 'max',
      });
    }
    await _player.open(
      Media(
        '${channel['url']}',
        httpHeaders: {
          'User-Agent': 'okhttp/4.12.0',
          if (channel['headers'] case final Map<Object?, Object?> headers)
            for (final MapEntry(:key, :value) in headers.entries) '$key': '$value',
        },
      ),
    );
    await _player.setSubtitleTrack(SubtitleTrack.no());
  }

  void _fail(String message) {
    if (!mounted) return;
    _patience?.cancel();
    _error = message;
    unawaited(_player.stop());
    _report();
  }

  /// One of each: every quality of a stream brings its own copy.
  List<T> _distinct<T>(List<T> tracks, (String, String?, String?) Function(T) about) {
    final seen = <(String?, String?)>{};
    return [
      for (final t in tracks)
        if (about(t) case (final id, final title, final language)
            when id != 'auto' && id != 'no' && seen.add((title, language)))
          t,
    ];
  }

  List<AudioTrack> get _audio => _distinct(_player.state.tracks.audio, (t) => (t.id, t.title, t.language));
  List<SubtitleTrack> get _captions =>
      _distinct(_player.state.tracks.subtitle, (t) => (t.id, t.title, t.language));

  void _report([Object? _]) {
    if (!mounted) return;
    final now = _player.state;
    final captions = _captions, audio = _audio;
    final chosen = now.track.audio;
    widget.controller.report({
      'status': switch (null) {
        _ when _error != null => 'error',
        _ when _opened == null => 'idle',
        _ when !_wantsPlay => 'paused',
        _ when _started && now.playing && !now.buffering => 'playing',
        _ => 'buffering',
      },
      'error': _error,
      'videoWidth': now.width ?? 0,
      'videoHeight': now.height ?? 0,
      'audioTracks': [
        for (final (i, t) in audio.indexed)
          {
            'index': i,
            'label': t.title ?? t.language ?? 'Audio ${i + 1}',
            'selected': chosen.id == 'auto' ? i == 0 : (t.title, t.language) == (chosen.title, chosen.language),
          },
      ],
      'hasCaptions': captions.isNotEmpty,
      'captionsOn': captions.any((t) => t.id == now.track.subtitle.id),
    });
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeFocus(
      child: ValueListenableBuilder(
        valueListenable: widget.controller.filled,
        builder: (context, filled, _) => Video(
          controller: _video,
          fit: filled ? BoxFit.cover : BoxFit.contain,
          controls: NoVideoControls,
          pauseUponEnteringBackgroundMode: false,
        ),
      ),
    ),
  );
}
