import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/models.dart';

enum PlayerStatus { idle, buffering, playing, paused, error }

class AudioTrack {
  const AudioTrack({required this.index, required this.label, required this.selected});
  final int index;
  final String label;
  final bool selected;
}

@immutable
class PlayerState {
  const PlayerState({
    this.status = PlayerStatus.idle,
    this.error,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.audioTracks = const [],
    this.hasCaptions = false,
    this.captionsOn = false,
  });
  final PlayerStatus status;

  /// A readable sentence when [status] is error.
  final String? error;
  final int videoWidth;
  final int videoHeight;
  final List<AudioTrack> audioTracks;
  final bool hasCaptions;
  final bool captionsOn;
}

/// A Mac: laid out like a television, used with keyboard and mouse.
bool get onMac => defaultTargetPlatform == TargetPlatform.macOS;

/// Controls the native Media3 (on a Mac: AVPlayer) player shown by [TvPlayerView]. Calls made before the native view
/// exists are applied once it does (the last open/quality/fill wins).
class TvPlayerController extends ValueNotifier<PlayerState> {
  TvPlayerController({this.resolve}) : super(const PlayerState());

  /// Turns a channel into one with an address the player can open. A thrown error's text is shown.
  final Future<Channel> Function(Channel channel)? resolve;

  /// The channel as the app knows it, before [resolve].
  Channel? _wanted;

  static const _viewType = 'my_tv/player';

  MethodChannel? _channel;
  int? _viewId;
  bool _disposed = false;
  Future<void> _chain = Future<void>.value();

  // Last requested state. Kept while attached as well as before a view
  // exists, so a recreated native view is restored to the same channel.
  Channel? _pendingChannel;
  Quality? _pendingQuality;
  bool? _pendingFill;

  /// Whether the picture fills the screen; only looked at where Flutter draws it.
  final _fill = ValueNotifier(false);
  bool? _pendingPlay;
  bool? _pendingCaptions;
  int? _pendingAudio;
  bool _pendingRetry = false;

  /// False when paused while the address was still being asked for.
  bool _playWhenOpened = true;

  Future<void> open(Channel channel, Quality quality) async {
    _playWhenOpened = true;
    final wanted = _wanted = channel.copyWith();
    if (resolve case final resolve?) {
      value = const PlayerState(status: PlayerStatus.buffering);
      _pendingChannel = null;
      _pendingQuality = quality;
      unawaited(_send('stop')); // the previous channel must not play on meanwhile
      try {
        channel = await resolve(channel);
      } catch (e) {
        if (!_disposed && identical(_wanted, wanted)) {
          value = PlayerState(status: PlayerStatus.error, error: '$e');
        }
        return;
      }
      if (_disposed || !identical(_wanted, wanted)) return; // another channel was chosen meanwhile
      if (!_playWhenOpened) return;
    }
    _pendingChannel = channel;
    _pendingQuality = quality;
    _pendingPlay = true;
    _pendingRetry = false;
    _pendingAudio = null; // track numbers belong to the previous channel
    await _send('open', {
      'id': channel.id,
      'url': channel.url,
      'headers': channel.headers,
      'licenseUrl': channel.licenseUrl,
      'source': channel.source.name,
      'isSamsung': channel.source == Source.samsung,
      'mimeHint': null,
      'quality': quality.name,
    });
  }

  Future<void> play() async {
    _playWhenOpened = true;
    if (_pendingChannel == null && _wanted != null) return open(_wanted!, _pendingQuality ?? Quality.auto);
    _pendingPlay = true;
    await _send('play');
  }

  Future<void> pause() async {
    _playWhenOpened = false;
    _pendingPlay = false;
    await _send('pause');
  }

  /// Prepares the current channel again, at the live edge.
  Future<void> retry() async {
    _playWhenOpened = true;
    if (_wanted case final wanted? when resolve != null && (_pendingChannel == null || value.status == PlayerStatus.error)) {
      return open(wanted, _pendingQuality ?? Quality.auto); // the old address may have run out
    }
    _pendingRetry = true;
    await _send('retry');
  }

  Future<void> setQuality(Quality quality) async {
    _pendingQuality = quality;
    await _send('setQuality', {'quality': quality.name});
  }

  /// true = fill the screen and crop, false = fit.
  Future<void> setFill(bool fill) async {
    _pendingFill = _fill.value = fill;
    await _send('setFill', {'fill': fill});
  }

  Future<void> selectAudio(int index) async {
    _pendingAudio = index;
    await _send('selectAudio', {'index': index});
  }

  Future<void> setCaptions(bool on) async {
    _pendingCaptions = on;
    await _send('setCaptions', {'on': on});
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final channel = _channel;
    _channel = null;
    _viewId = null;
    if (channel != null) {
      channel.setMethodCallHandler(null);
      unawaited(_sendDispose(channel));
    }
    _fill.dispose();
    super.dispose();
  }

  Future<void> _sendDispose(MethodChannel channel) async {
    try {
      await channel.invokeMethod<void>('dispose');
    } catch (_) {
      return;
    }
  }

  Future<void> _send(String method, [Object? arguments]) {
    final channel = _channel;
    if (channel == null || _disposed) return Future<void>.value();
    return _enqueue(() async {
      if (_disposed || !identical(_channel, channel)) return;
      try {
        await channel.invokeMethod<void>(method, arguments);
      } catch (_) {
        // The native view may already be gone (teardown race). Native
        // playback errors are reported through state, not this future.
        return;
      }
    });
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final run = _chain.then((_) async {
      try {
        await operation();
      } catch (_) {
        return;
      }
    });
    _chain = run;
    return run;
  }

  void _attach(int viewId) {
    if (_disposed) {
      unawaited(_sendDispose(MethodChannel('${_viewType}_$viewId')));
      return;
    }
    if (_viewId == viewId && _channel != null) return;
    _detach(_viewId);
    final channel = MethodChannel('${_viewType}_$viewId');
    _channel = channel;
    _viewId = viewId;
    channel.setMethodCallHandler(_handleNativeCall);
    unawaited(_applyPending(channel));
  }

  void _detach(int? viewId) {
    if (viewId == null || _viewId != viewId) return;
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _viewId = null;
  }

  Future<void> _applyPending(MethodChannel channel) {
    return _enqueue(() async {
      Future<void> invoke(String method, [Object? arguments]) async {
        if (_disposed || !identical(_channel, channel)) return;
        try {
          await channel.invokeMethod<void>(method, arguments);
        } catch (_) {
          return;
        }
      }

      final pendingChannel = _pendingChannel;
      var opened = false;
      if (pendingChannel != null) {
        await invoke('open', {
          'id': pendingChannel.id,
          'url': pendingChannel.url,
          'headers': pendingChannel.headers,
          'licenseUrl': pendingChannel.licenseUrl,
          'source': pendingChannel.source.name,
          'isSamsung': pendingChannel.source == Source.samsung,
          'mimeHint': null,
          'quality': (_pendingQuality ?? Quality.auto).name,
        });
        opened = true;
      } else if (_pendingQuality != null) {
        await invoke('setQuality', {'quality': _pendingQuality!.name});
      }
      if (_pendingFill != null) {
        await invoke('setFill', {'fill': _pendingFill});
      }
      if (_pendingCaptions != null) {
        await invoke('setCaptions', {'on': _pendingCaptions});
      }
      if (_pendingAudio != null) {
        await invoke('selectAudio', {'index': _pendingAudio});
      }
      if (_pendingRetry && !opened) {
        await invoke('retry');
      }
      final pendingPlay = _pendingPlay;
      if (pendingPlay != null) {
        await invoke(pendingPlay ? 'play' : 'pause');
      }
    });
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed || call.method != 'state') return null;
    if (_wanted != null && _pendingChannel == null) return null; // still about the previous channel
    final arguments = call.arguments;
    if (arguments is! Map) return null;
    final rawTracks = arguments['audioTracks'];
    final tracks = <AudioTrack>[
      if (rawTracks is List)
        for (final track in rawTracks)
          if (track is Map)
            AudioTrack(
              index: (track['index'] as num?)?.toInt() ?? 0,
              label: '${track['label'] ?? 'Audio'}',
              selected: track['selected'] == true,
            ),
    ];
    if (_disposed) return null;
    try {
      value = PlayerState(
        status:
            PlayerStatus.values.asNameMap()[arguments['status']] ?? PlayerStatus.idle,
        error: arguments['error'] as String?,
        videoWidth: (arguments['videoWidth'] as num?)?.toInt() ?? 0,
        videoHeight: (arguments['videoHeight'] as num?)?.toInt() ?? 0,
        audioTracks: tracks,
        hasCaptions: arguments['hasCaptions'] == true,
        captionsOn: arguments['captionsOn'] == true,
      );
    } catch (_) {
      // Disposed while a late native event was in flight; ignore it.
      return null;
    }
    return null;
  }
}

class TvPlayerView extends StatelessWidget {
  const TvPlayerView({super.key, required this.controller});
  final TvPlayerController controller;
  @override
  Widget build(BuildContext context) => onMac ? _TexturePlayer(controller: controller) : _PlayerView(controller: controller);
}

class _PlayerView extends StatefulWidget {
  const _PlayerView({required this.controller});
  final TvPlayerController controller;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView> {
  int? _viewId;

  @override
  void didUpdateWidget(_PlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._detach(_viewId);
      final viewId = _viewId;
      if (viewId != null) widget.controller._attach(viewId);
    }
  }

  @override
  void dispose() {
    widget.controller._detach(_viewId);
    _viewId = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Flutter owns every tap and remote key: the native view must neither
    // receive touches/focus nor report itself as focusable.
    return IgnorePointer(
      child: ExcludeFocus(
        child: PlatformViewLink(
          viewType: TvPlayerController._viewType,
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: const {},
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          ),
          onCreatePlatformView: (params) {
            _viewId = params.id;
            return PlatformViewsService.initExpensiveAndroidView(
              id: params.id,
              viewType: TvPlayerController._viewType,
              layoutDirection: TextDirection.ltr,
              creationParams: null,
              creationParamsCodec: const StandardMessageCodec(),
              // No onFocus: this view must never take framework focus.
            )..addOnPlatformViewCreatedListener((viewId) {
                params.onPlatformViewCreated(viewId);
                if (!mounted) {
                  widget.controller._detach(viewId);
                  return;
                }
                widget.controller._attach(viewId);
              })
              ..create();
          },
        ),
      ),
    );
  }
}

/// The Mac's player draws into a texture; see macos/Runner/TvPlayer.swift.
class _TexturePlayer extends StatefulWidget {
  const _TexturePlayer({required this.controller});
  final TvPlayerController controller;

  @override
  State<_TexturePlayer> createState() => _TexturePlayerState();
}

class _TexturePlayerState extends State<_TexturePlayer> {
  static const _players = MethodChannel(TvPlayerController._viewType);
  int? _id;

  @override
  void initState() {
    super.initState();
    unawaited(_create());
  }

  Future<void> _create() async {
    final id = await _players.invokeMethod<int>('create');
    if (id == null) return;
    if (!mounted) return _players.invokeMethod<void>('release', id);
    setState(() => _id = id);
    widget.controller._attach(id);
  }

  @override
  void didUpdateWidget(_TexturePlayer old) {
    super.didUpdateWidget(old);
    if (_id case final id? when old.controller != widget.controller) {
      old.controller._detach(id);
      widget.controller._attach(id);
    }
  }

  @override
  void dispose() {
    if (_id case final id?) {
      widget.controller._detach(id);
      unawaited(_players.invokeMethod<void>('release', id));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.controller._fill]),
    builder: (context, _) {
      final PlayerState(:videoWidth, :videoHeight) = widget.controller.value;
      final id = _id;
      if (id == null || videoWidth == 0 || videoHeight == 0) return const SizedBox.expand();
      return FittedBox(
        fit: widget.controller._fill.value ? BoxFit.cover : BoxFit.contain,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: videoWidth.toDouble(),
          height: videoHeight.toDouble(),
          child: Texture(textureId: id),
        ),
      );
    },
  );
}
