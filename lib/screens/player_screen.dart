import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../services/tv_player.dart';
import '../theme/theme.dart';
import '../widgets/channel_card.dart';
import '../widgets/channel_menu.dart';
import '../widgets/channel_panel.dart';
import '../widgets/glass.dart';
import '../widgets/motion.dart';
import '../widgets/number_entry.dart';
import '../widgets/pressable.dart';
import '../widgets/show_picture.dart';

/// Full-screen live player: the native view with Flutter controls on top.
///
/// Channel changes update the details at once but wait about 300 ms before
/// opening the stream, so fast zapping does not start every channel. Player
/// states that arrive before the new open belong to the old channel and are
/// ignored until the new channel has been opened.
///
/// [PlayerScreen] keeps the original constructor and adds one optional
/// [playerController] so tests can inject a fake controller. When a controller
/// is injected the native view is replaced by a plain black box, which keeps
/// widget tests free of platform views.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channel, required this.list, this.playerController});

  final Channel channel;
  final List<Channel> list;
  final TvPlayerController? playerController;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

enum _ListKind { none, quality, audio, sleep }

/// A line in one of the player's lists.
typedef _Option = ({String key, String label, bool selected, VoidCallback onTap});

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  static const _hideAfter = Duration(seconds: 5);
  static const _tuneDelay = Duration(milliseconds: 300);
  static const _digitDelay = Duration(milliseconds: 1500);
  static const _noticeFor = Duration(milliseconds: 2500);

  static final _selectKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  /// The sleep time the user has been warned of.
  DateTime? _warnedOf;

  late TvPlayerController _controller;
  late bool _ownsController;
  late List<Channel> _channels;
  late int _index;

  bool _isTv = false;
  bool _started = false;

  /// Bumped on every displayed channel change; [_openedGeneration] is the
  /// generation whose stream has actually been opened.
  int _generation = 0;
  int _openedGeneration = -1;

  /// The generation that has shown a picture; until then the tuning screen covers the video.
  int _playedGeneration = -1;

  /// Which way the last change went, for the direction the details slide in.
  int _direction = 1;

  /// The native video can't be scaled or clipped, so it only exists while the page stands still.
  bool _still = false;
  Animation<double>? _routeMove;
  String? _openedChannelId;

  PlayerState _playerState = const PlayerState(status: PlayerStatus.buffering);
  bool _controlsVisible = false;
  bool _canPop = false;
  bool _fill = false;
  String _digitBuffer = '';
  String? _notice;
  bool _wasPlayingBeforeBackground = false;
  bool _backHandledThisFrame = false;

  _ListKind _openListKind = _ListKind.none;
  FocusNode? _listReturnFocus;
  List<FocusNode> _listFocusNodes = const [];

  Timer? _hideTimer;
  Timer? _tuneTimer;
  Timer? _digitTimer;
  Timer? _noticeTimer;
  Timer? _clockTimer;

  final _rootFocus = FocusNode(debugLabel: 'player-root');
  final _playPauseFocus = FocusNode(debugLabel: 'player-play-pause');
  final _favouriteFocus = FocusNode(debugLabel: 'player-favourite');
  final _channelsFocus = FocusNode(debugLabel: 'player-channels');
  final _lastFocus = FocusNode(debugLabel: 'player-last');
  final _sleepFocus = FocusNode(debugLabel: 'player-sleep');
  final _qualityFocus = FocusNode(debugLabel: 'player-quality');
  final _fillFocus = FocusNode(debugLabel: 'player-fill');
  final _numberFocus = FocusNode(debugLabel: 'player-number');
  final _audioFocus = FocusNode(debugLabel: 'player-audio');
  final _captionsFocus = FocusNode(debugLabel: 'player-captions');
  final _tryAgainFocus = FocusNode(debugLabel: 'player-try-again');
  final _nextFocus = FocusNode(debugLabel: 'player-next');
  final _backFocus = FocusNode(debugLabel: 'player-back');

  Channel get _channel => _channels[_index];

  /// State shown for the displayed channel. While a zap is still debouncing
  /// the old channel's state must not appear, so this reads as buffering.
  PlayerState get _state =>
      _openedGeneration == _generation ? _playerState : const PlayerState(status: PlayerStatus.buffering);

  bool get _isError => _state.status == PlayerStatus.error;

  bool get _shouldStayVisible =>
      _openListKind != _ListKind.none || _state.status == PlayerStatus.paused || _state.status == PlayerStatus.error;

  AppState? _readState() {
    try {
      return AppScope.read(context);
    } catch (_) {
      return null;
    }
  }

  void _swallow(Future<void> future) {
    unawaited(future.then((_) {}, onError: (Object _) {}));
  }

  @override
  void initState() {
    super.initState();
    _ownsController = widget.playerController == null;
    _controller = widget.playerController ?? TvPlayerController(resolve: AppScope.read(context).resolveStream);
    _channels = widget.list.contains(widget.channel) ? List<Channel>.of(widget.list) : [widget.channel, ...widget.list];
    _index = _channels.indexWhere((c) => c.id == widget.channel.id);
    if (_index < 0) _index = 0;
    _controller
      ..addListener(_onPlayerState)
      ..onBrowserCommand = _onBrowserCommand;
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      setState(() {});
      final sleepAt = _readState()?.sleepAt.value;
      if (sleepAt == null || sleepAt == _warnedOf) return;
      if (sleepAt.difference(DateTime.now()) > const Duration(minutes: 1)) return;
      _warnedOf = sleepAt;
      _showNotice('Sleep timer: closing in a minute');
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTv = _readState()?.isTv ?? false;
    final move = ModalRoute.of(context)?.animation;
    if (!identical(move, _routeMove)) {
      _routeMove?.removeStatusListener(_onRouteMove);
      _routeMove = move?..addStatusListener(_onRouteMove);
      _still = move?.isCompleted ?? true;
    }
    // A dialog above the player has closed.
    if ((ModalRoute.isCurrentOf(context) ?? true) && _started) _restartHideTimer();
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  void _onRouteMove(AnimationStatus status) {
    if (mounted && _still != status.isCompleted) setState(() => _still = status.isCompleted);
  }

  /// First open happens after the first frame, so no listener is notified
  /// during build.
  void _start() {
    if (!mounted) return;
    _applyPhoneChrome();
    _openCurrent(_generation);
    _showControls(focus: _restFocus);
  }

  /// A remote has its own back button.
  bool get _showBack => !_isTv || onDesktop;

  void _applyPhoneChrome() {
    if (_isTv || !mounted) return;
    _swallow(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    _swallow(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _restoreChrome() {
    _swallow(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    _swallow(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  @override
  void dispose() {
    _routeMove?.removeStatusListener(_onRouteMove);
    _hideTimer?.cancel();
    _tuneTimer?.cancel();
    _digitTimer?.cancel();
    _noticeTimer?.cancel();
    _clockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onPlayerState);
    if (_ownsController) _controller.dispose();
    for (final node in [
      _rootFocus,
      _playPauseFocus,
      _favouriteFocus,
      _channelsFocus,
      _lastFocus,
      _sleepFocus,
      _qualityFocus,
      _fillFocus,
      _numberFocus,
      _audioFocus,
      _captionsFocus,
      _tryAgainFocus,
      _nextFocus,
      _backFocus,
      ..._listFocusNodes,
    ]) {
      node.dispose();
    }
    if (!_isTv) _restoreChrome();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Opening channels

  void _openCurrent(int generation) {
    if (!mounted) return;
    final channel = _channel;
    _openedGeneration = generation;
    _openedChannelId = channel.id;
    final quality = _readState()?.settings.quality ?? Quality.auto;
    _swallow(_controller.open(channel, quality));
    // Chosen, not merely displayed: markWatched runs when the debounced open
    // fires, never during build.
    _readState()?.markWatched(channel);
    if (_readState() case final state?) _swallow(state.ensureGuide(channel));
    if (_fill) _swallow(_controller.setFill(true));
  }

  void _gotoIndex(int index) {
    if (!mounted || _channels.isEmpty) return;
    final length = _channels.length;
    final wrapped = ((index % length) + length) % length;
    if (_channels[wrapped].id == _openedChannelId && _openedGeneration == _generation) return;
    _generation++;
    final generation = _generation;
    _tuneTimer?.cancel();
    _digitTimer?.cancel();
    final staleListNodes = _listFocusNodes;
    setState(() {
      _direction = index < _index ? -1 : 1;
      _index = wrapped;
      _playerState = const PlayerState(status: PlayerStatus.buffering);
      _controlsVisible = true;
      _digitBuffer = '';
      _openListKind = _ListKind.none;
      _listFocusNodes = const [];
      _listReturnFocus = null;
    });
    _scheduleDisposeNodes(staleListNodes);
    _tuneTimer = Timer(_tuneDelay, () {
      if (mounted && generation == _generation) _openCurrent(generation);
    });
    _requestFocusSoon(_restFocus);
    _restartHideTimer();
  }

  /// What is chosen on the page of a protected channel, which has the same buttons as this one.
  Object? _onBrowserCommand(String command, String value) {
    final appState = _readState();
    if (!mounted || appState == null) return null;
    Object? change(VoidCallback go) {
      final before = _generation;
      _notice = null;
      go();
      return _generation != before ? true : {'notice': ?_notice};
    }

    switch (command) {
      case 'next':
        return change(_nextChannel);
      case 'previous':
        return change(_previousChannel);
      case 'last':
        return change(_lastChannel);
      case 'tune':
        return change(() {
          _digitBuffer = value;
          _tuneByNumber();
        });
      case 'open':
        final channel = _channels.where((c) => c.id == value).firstOrNull;
        return channel == null ? null : change(() => _gotoChannel(channel));
      case 'channels':
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        return {
          'current': _channel.id,
          'channels': [
            for (final c in _channels.map((c) => appState.byId(c.id) ?? c))
              [c.id, c.number, c.name, c.nowAt(nowMs)?.title ?? c.group],
          ],
        };
      case 'back':
        _leave();
        return null;
      case 'favourite':
        _toggleFavourite();
      case 'quality':
        if (Quality.values.asNameMap()[value] case final quality?) _chooseQuality(quality);
      case 'sleep':
        final minutes = int.tryParse(value) ?? 0;
        _chooseSleep(minutes == 0 ? null : Duration(minutes: minutes));
        return {'info': _browserInfo(appState), 'notice': _notice};
      case 'number':
        final number = int.tryParse(value) ?? 0;
        appState.setNumber(_channel, number < 1 ? null : number);
    }
    return {'info': _browserInfo(appState)};
  }

  Map<String, Object?> _browserInfo(AppState appState) {
    final channel = appState.byId(_channel.id) ?? _channel;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs), next = channel.nextAt(nowMs);
    return {
      'about': _about(channel, const PlayerState()),
      'logo': channel.logo,
      'number': channel.number,
      'ownNumber': appState.settings.numbers.containsKey(channel.id),
      'favourite': appState.isFavourite(channel.id),
      'quality': appState.settings.quality.name,
      'qualities': [
        for (final q in Quality.values) {'id': q.name, 'label': q.label},
      ],
      'sleep': _sleepLabel,
      'sleeping': appState.sleepAt.value != null,
      if (now != null) 'now': {'title': now.title, 'start': now.startMs, 'end': now.endMs},
      if (next != null) 'next': {'title': next.title, 'start': next.startMs},
    };
  }

  void _nextChannel() => _gotoIndex(_index + 1);

  void _previousChannel() => _gotoIndex(_index - 1);

  void _gotoChannel(Channel channel) {
    var index = _channels.indexWhere((c) => c.id == channel.id);
    if (index < 0) {
      final all = _readState()?.channels ?? const <Channel>[];
      index = all.indexWhere((c) => c.id == channel.id);
      if (index < 0) return;
      setState(() => _channels = List<Channel>.of(all));
    }
    _gotoIndex(index);
  }

  /// Back to the channel watched before this one, and with the next press here again.
  void _lastChannel() {
    final state = _readState();
    for (final id in state?.settings.recent ?? const <String>[]) {
      if (id == _channel.id) continue;
      final before = _channels.where((c) => c.id == id).firstOrNull ?? state?.byId(id);
      if (before != null) return _gotoChannel(before);
    }
    _showNotice('No earlier channel');
  }

  void _onDigit(String digit) {
    if (_digitBuffer.length >= 4) return;
    setState(() => _digitBuffer += digit);
    _digitTimer?.cancel();
    _digitTimer = Timer(_digitDelay, _tuneByNumber);
    _poke();
  }

  void _tuneByNumber() {
    if (!mounted) return;
    final text = _digitBuffer;
    setState(() => _digitBuffer = '');
    final number = int.tryParse(text);
    if (number == null) return;
    if (number == 0) return _lastChannel(); // like a set-top box
    // The numbers may have changed since the list was made.
    final inList = _channels.indexWhere((c) => (_readState()?.byId(c.id) ?? c).number == number);
    if (inList >= 0) {
      _gotoIndex(inList);
      return;
    }
    final all = _readState()?.channels ?? const <Channel>[];
    final inAll = all.indexWhere((c) => c.number == number);
    if (inAll >= 0) {
      setState(() => _channels = List<Channel>.of(all));
      _gotoIndex(inAll);
      return;
    }
    _showNotice('No channel $number');
  }

  void _showNotice(String message) {
    if (!mounted) return;
    setState(() => _notice = message);
    _noticeTimer?.cancel();
    _noticeTimer = Timer(_noticeFor, () {
      if (mounted) setState(() => _notice = null);
    });
  }

  // ---------------------------------------------------------------------------
  // Player state

  void _onPlayerState() {
    if (!mounted) return;
    // A state from before the current channel was opened belongs to the
    // previous channel; do not show it under the new channel's details.
    if (_openedGeneration != _generation) return;
    final next = _controller.value;
    final previousStatus = _playerState.status;
    final nextStatus = next.status;
    if (nextStatus == PlayerStatus.error && previousStatus != PlayerStatus.error) {
      if (!_controller.isProtected) _readState()?.channelFailed(_channel);
    } else if (nextStatus == PlayerStatus.playing && _playedGeneration != _generation) {
      _readState()?.channelPlayed(_channel);
    }
    final staleListNodes = nextStatus == PlayerStatus.error ? _listFocusNodes : const <FocusNode>[];
    setState(() {
      _playerState = next;
      if (nextStatus == PlayerStatus.playing) _playedGeneration = _generation;
      if (nextStatus == PlayerStatus.error && _openListKind != _ListKind.none) {
        _openListKind = _ListKind.none;
        _listFocusNodes = const [];
        _listReturnFocus = null;
      }
    });
    if (staleListNodes.isNotEmpty) _scheduleDisposeNodes(staleListNodes);
    if (nextStatus == PlayerStatus.error) {
      _hideTimer?.cancel();
      if (!_controlsVisible) setState(() => _controlsVisible = true);
      _requestFocusSoon(_tryAgainFocus);
    } else if (nextStatus == PlayerStatus.paused && previousStatus != PlayerStatus.paused) {
      if (!_controlsVisible) setState(() => _controlsVisible = true);
      _hideTimer?.cancel();
      _recoverFocusIfLost();
    } else if (previousStatus == PlayerStatus.error && nextStatus != PlayerStatus.error) {
      if (_controlsVisible && _openListKind == _ListKind.none) _requestFocusSoon(_restFocus);
      _restartHideTimer();
    } else if (previousStatus == PlayerStatus.paused && nextStatus == PlayerStatus.playing) {
      _restartHideTimer();
    }
    _recoverFocusIfLost();
  }

  /// If the focused button vanished (error cleared, track list changed),
  /// focus falls to the focus scope and keys would stop reaching this page.
  /// Put it back on a node that is still in the tree.
  void _recoverFocusIfLost() {
    // Decide after the frame: a focus restore queued earlier in the same
    // turn (for example returning focus when a list closes) must win, and
    // a node that is about to unmount still looks focused until then.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _covered) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null) return;
      final known = <FocusNode>[
        _rootFocus,
        _playPauseFocus,
        _favouriteFocus,
        _channelsFocus,
        _lastFocus,
        _sleepFocus,
        _qualityFocus,
        _fillFocus,
        _numberFocus,
        _audioFocus,
        _captionsFocus,
        _tryAgainFocus,
        _nextFocus,
        _backFocus,
        ..._listFocusNodes,
      ];
      if (known.contains(primary)) return;
      // Decide and request in this same hop: requesting through another
      // post-frame hop would apply a stale decision after later input.
      final FocusNode target;
      if (_openListKind != _ListKind.none && _listFocusNodes.isNotEmpty) {
        target = _listFocusNodes.first;
      } else if (_isError) {
        target = _tryAgainFocus;
      } else if (_controlsVisible) {
        target = _restFocus;
      } else {
        target = _rootFocus;
      }
      if (target.context != null) target.requestFocus();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || onDesktop) return; // a computer's window may play on behind others
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        // A channel still loading counts too, or it would start playing behind other apps.
        if (_state.status == PlayerStatus.playing || _state.status == PlayerStatus.buffering) {
          _wasPlayingBeforeBackground = true;
          _tuneTimer?.cancel();
          _swallow(_controller.pause());
        }
      case AppLifecycleState.resumed:
        if (_wasPlayingBeforeBackground) {
          _wasPlayingBeforeBackground = false;
          if (_openedGeneration == _generation) {
            _swallow(_controller.retry());
          } else {
            _openCurrent(_generation); // the change was cut short by leaving the app
          }
        }
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Controls visibility and focus

  /// Where the focus waits. With a remote that is the picture and not a button, so that Left and
  /// Right go on changing the channel while its details are shown.
  FocusNode get _restFocus => _isTv ? _rootFocus : _playPauseFocus;

  /// A dialog is open above the player and keeps the focus.
  bool get _covered => _dialogOpen || !(ModalRoute.of(context)?.isCurrent ?? true);
  bool _dialogOpen = false;

  void _requestFocusSoon(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _covered) return;
      if (node.context != null) node.requestFocus();
    });
  }

  void _scheduleDisposeNodes(List<FocusNode> nodes) {
    if (nodes.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in nodes) {
        node.dispose();
      }
    });
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!_controlsVisible || _shouldStayVisible || _covered) return;
    _hideTimer = Timer(_hideAfter, () {
      if (!mounted) return;
      if (_controlsVisible && !_shouldStayVisible) _hideControls();
    });
  }

  void _poke() => _restartHideTimer();

  void _showControls({FocusNode? focus}) {
    if (!mounted) return;
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _restartHideTimer();
    if (focus != null) _requestFocusSoon(focus);
  }

  void _hideControls() {
    if (!mounted || !_controlsVisible) return;
    _hideTimer?.cancel();
    setState(() => _controlsVisible = false);
    _requestFocusSoon(_rootFocus);
  }

  List<FocusNode> get _controlsFocusOrder {
    final nodes = <FocusNode>[];
    if (_showBack) nodes.add(_backFocus);
    nodes
      ..add(_playPauseFocus)
      ..add(_favouriteFocus)
      ..add(_channelsFocus)
      ..add(_lastFocus)
      ..add(_qualityFocus)
      ..add(_sleepFocus)
      ..add(_fillFocus)
      ..add(_numberFocus);
    if (_state.audioTracks.length > 1) nodes.add(_audioFocus);
    if (_state.hasCaptions) nodes.add(_captionsFocus);
    return nodes;
  }

  void _moveFocus(List<FocusNode> nodes, int delta) {
    if (nodes.isEmpty) return;
    final current = nodes.indexWhere((n) => n.hasPrimaryFocus);
    if (current < 0) {
      _requestFocusSoon(nodes.contains(_playPauseFocus) ? _playPauseFocus : nodes.first);
      return;
    }
    final target = (current + delta).clamp(0, nodes.length - 1);
    if (nodes[target].context != null) nodes[target].requestFocus();
  }

  // ---------------------------------------------------------------------------
  // Lists (quality and audio)

  List<_Option> _options(_ListKind kind) => switch (kind) {
    _ListKind.none => const [],
    _ListKind.quality => [
      for (final q in Quality.values)
        (
          key: 'quality-option-${q.name}',
          label: q.label,
          selected: q == (_readState()?.settings.quality ?? Quality.auto),
          onTap: () => _chooseQuality(q),
        ),
    ],
    _ListKind.audio => [
      for (final t in _state.audioTracks)
        (
          key: 'audio-option-${t.index}',
          label: t.label.isEmpty ? 'Track ${t.index + 1}' : t.label,
          selected: t.selected,
          onTap: () => _chooseAudio(t),
        ),
    ],
    _ListKind.sleep => [
      (
        key: 'sleep-option-0',
        label: 'Off',
        selected: _readState()?.sleepAt.value == null,
        onTap: () => _chooseSleep(null),
      ),
      for (final minutes in const [30, 60, 90])
        (
          key: 'sleep-option-$minutes',
          label: '$minutes minutes',
          selected: false,
          onTap: () => _chooseSleep(Duration(minutes: minutes)),
        ),
    ],
  };

  void _openList(_ListKind kind) {
    final options = _options(kind);
    if (options.length <= 1) return;
    final selected = options.indexWhere((o) => o.selected);
    final nodes = [for (var i = 0; i < options.length; i++) FocusNode(debugLabel: 'player-list-$i')];
    setState(() {
      _openListKind = kind;
      _listFocusNodes = nodes;
      _listReturnFocus = switch (kind) {
        _ListKind.quality => _qualityFocus,
        _ListKind.sleep => _sleepFocus,
        _ => _audioFocus,
      };
    });
    _hideTimer?.cancel();
    _requestFocusSoon(nodes[selected < 0 ? 0 : selected]);
  }

  void _closeList({FocusNode? returnFocus}) {
    if (_openListKind == _ListKind.none) return;
    final stale = _listFocusNodes;
    final target = returnFocus ?? _listReturnFocus ?? _playPauseFocus;
    setState(() {
      _openListKind = _ListKind.none;
      _listFocusNodes = const [];
      _listReturnFocus = null;
    });
    _scheduleDisposeNodes(stale);
    _restartHideTimer();
    _requestFocusSoon(_controlsVisible ? target : _rootFocus);
  }

  void _chooseQuality(Quality quality) {
    _closeList(returnFocus: _qualityFocus);
    final appState = _readState();
    if (appState != null && appState.settings.quality != quality) appState.setQuality(quality);
    _swallow(_controller.setQuality(quality));
    _poke();
  }

  void _chooseSleep(Duration? time) {
    _closeList(returnFocus: _sleepFocus);
    _readState()?.sleepIn(time);
    _showNotice(time == null ? 'Sleep timer is off' : 'The app closes in ${time.inMinutes} minutes');
    _poke();
  }

  String get _sleepLabel {
    final at = _readState()?.sleepAt.value;
    if (at == null) return 'Sleep timer';
    return 'Sleep in ${(at.difference(DateTime.now()).inSeconds / 60).ceil()} min';
  }

  void _chooseAudio(AudioTrack track) {
    _closeList(returnFocus: _audioFocus);
    _swallow(_controller.selectAudio(track.index));
    _poke();
  }

  // ---------------------------------------------------------------------------
  // Button actions

  void _togglePlayPause() {
    _poke();
    if (_state.status == PlayerStatus.playing) {
      _swallow(_controller.pause());
    } else {
      _swallow(_controller.play());
    }
  }

  void _toggleFavourite() {
    _readState()?.toggleFavourite(_channel);
    if (mounted) setState(() {});
    _poke();
  }

  Future<void> _editNumber() async {
    _hideTimer?.cancel();
    _dialogOpen = true;
    await showNumberDialog(context, _channel);
    _dialogOpen = false;
    _showControls(focus: _numberFocus);
  }

  Future<void> _openChannels() async {
    if (_dialogOpen) return;
    _hideControls();
    _dialogOpen = true;
    final chosen = await showChannelPanel(context, _channels, _channel);
    _dialogOpen = false;
    if (!mounted) return;
    _requestFocusSoon(_rootFocus);
    if (chosen != null && chosen.id != _channel.id) _gotoChannel(chosen);
  }

  void _toggleFill() {
    setState(() => _fill = !_fill);
    _swallow(_controller.setFill(_fill));
    _poke();
  }

  void _toggleCaptions() {
    _swallow(_controller.setCaptions(!_state.captionsOn));
    _poke();
  }

  void _onMediaKey(LogicalKeyboardKey key) {
    _poke();
    if (key == LogicalKeyboardKey.mediaPlay) {
      _swallow(_controller.play());
    } else if (key == LogicalKeyboardKey.mediaPause) {
      _swallow(_controller.pause());
    } else if (_state.status == PlayerStatus.playing) {
      _swallow(_controller.pause());
    } else {
      _swallow(_controller.play());
    }
  }

  void _leave() {
    if (!mounted) return;
    // PopScope refuses pops while _canPop is false, including programmatic
    // ones, so allow the pop first. Two post-frame hops let the route pick
    // up the new canPop value before popping.
    if (_canPop) {
      _popNow();
      return;
    }
    setState(() => _canPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _popNow();
    });
  }

  void _popNow() {
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  void _handleBack() {
    if (!mounted || _backHandledThisFrame) return;
    // The same press can arrive as both a key event and a pop request;
    // only act once per frame.
    _backHandledThisFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _backHandledThisFrame = false);
    if (!_isTv) {
      _leave();
      return;
    }
    if (_openListKind != _ListKind.none) {
      _closeList();
      return;
    }
    if (_digitBuffer.isNotEmpty) {
      _digitTimer?.cancel();
      setState(() => _digitBuffer = '');
      _poke();
      return;
    }
    if (_isError || !_controlsVisible) {
      _leave();
      return;
    }
    _hideControls();
  }

  void _onTapToggle() {
    if (_openListKind != _ListKind.none) {
      _closeList();
      return;
    }
    if (_controlsVisible) {
      if (_shouldStayVisible) {
        _poke();
      } else {
        _hideControls();
      }
    } else {
      _showControls(focus: _isTv ? _rootFocus : null);
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -200) {
      _nextChannel();
    } else if (velocity > 200) {
      _previousChannel();
    }
  }

  // ---------------------------------------------------------------------------
  // TV keys

  KeyEventResult _onRootKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final isDown = event is KeyDownEvent;

    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (isDown) _onMediaKey(key);
      return KeyEventResult.handled;
    }

    if (onDesktop && key == LogicalKeyboardKey.space) {
      if (isDown) _togglePlayPause();
      return KeyEventResult.handled;
    }

    final digit = digitKeys[key];
    if (digit != null) {
      if (isDown && _openListKind == _ListKind.none && _digitBuffer.length < 4) _onDigit(digit);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.channelUp || key == LogicalKeyboardKey.channelDown) {
      if (isDown) {
        if (key == LogicalKeyboardKey.channelUp) {
          _nextChannel();
        } else {
          _previousChannel();
        }
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.guide || key == LogicalKeyboardKey.mediaLast) {
      if (isDown) key == LogicalKeyboardKey.guide ? unawaited(_openChannels()) : _lastChannel();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.browserBack || key == LogicalKeyboardKey.escape) {
      if (isDown) _handleBack();
      return KeyEventResult.handled;
    }

    if (!isDown) return KeyEventResult.ignored;

    if (_openListKind != _ListKind.none) {
      if (key == LogicalKeyboardKey.arrowUp) {
        _moveFocus(_listFocusNodes, -1);
        _poke();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _moveFocus(_listFocusNodes, 1);
        _poke();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final back = key == LogicalKeyboardKey.arrowLeft, on = key == LogicalKeyboardKey.arrowRight;
    final up = key == LogicalKeyboardKey.arrowUp, down = key == LogicalKeyboardKey.arrowDown;

    // Among the buttons, Left and Right move along them and Up and Down leave them.
    if (_controlsVisible && !_isError && _controlsFocusOrder.any((n) => n.hasPrimaryFocus)) {
      if (back || on) {
        _moveFocus(_controlsFocusOrder, back ? -1 : 1);
        _poke();
        return KeyEventResult.handled;
      }
      if (up || down) {
        if (_shouldStayVisible) {
          _rootFocus.requestFocus();
        } else {
          _hideControls();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (back || on) {
      back ? _previousChannel() : _nextChannel();
      return KeyEventResult.handled;
    }
    if (_isError) {
      if (!up && !down) return KeyEventResult.ignored;
      _moveFocus([_tryAgainFocus, _nextFocus], up ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (up ||
        down ||
        key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.contextMenu ||
        _selectKeys.contains(key)) {
      // Act on key down: focus moves to play/pause before the matching key
      // up, and Pressable only fires when it saw the down, so OK does not
      // also press the button it lands on.
      _showControls(focus: _playPauseFocus);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---------------------------------------------------------------------------
  // Build

  String _clockText() {
    final now = DateTime.now();
    final hour = now.hour.toString().padLeft(2, '0');
    final minute = now.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  static String _timeText(int ms) {
    final date = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    final channel = appState.byId(_channel.id) ?? _channel; // with the latest guide
    final state = _state;
    final isTv = appState.isTv;
    final waiting = state.status == PlayerStatus.buffering || state.status == PlayerStatus.idle;
    final covered = !_still || _playedGeneration != _generation;
    final gutter = Tok.gutter(isTv);

    return PopScope(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: Focus(
        key: const ValueKey('player-root-focus'),
        focusNode: _rootFocus,
        onKeyEvent: _onRootKey,
        child: Material(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.playerController == null && _still) TvPlayerView(controller: _controller),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: covered ? 1 : 0,
                  // Down at once, up slowly: the picture fades in from the channel's colour.
                  duration: covered ? Duration.zero : const Duration(milliseconds: 500),
                  child: _backdrop(channel),
                ),
              ),
              MouseRegion(
                onHover: onDesktop ? (_) => _showControls() : null,
                cursor: _controlsVisible ? MouseCursor.defer : SystemMouseCursors.none,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onTapToggle,
                  onVerticalDragEnd: _onVerticalDragEnd,
                  child: const SizedBox.expand(),
                ),
              ),
              IgnorePointer(
                child: Reveal(visible: waiting, builder: (_) => _tuning(channel, gutter)),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Reveal(
                  visible: _controlsVisible,
                  offset: const Offset(0, -0.4),
                  builder: (_) => _topBar(gutter),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Reveal(
                  visible: _controlsVisible,
                  offset: const Offset(0, 0.25),
                  builder: (context) => _controlsPanel(appState, channel, state, gutter),
                ),
              ),
              if (_digitBuffer.isNotEmpty)
                _toast(
                  Alignment.topRight,
                  Text(
                    'Channel $_digitBuffer',
                    key: const ValueKey('channel-number-chip'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Tok.text),
                  ),
                ),
              if (_notice != null)
                _toast(
                  Alignment.topCenter,
                  Text(
                    _notice!,
                    key: const ValueKey('player-notice'),
                    style: const TextStyle(fontSize: 15, color: Tok.text),
                  ),
                ),
              if (_isError) _errorPanel(state, gutter),
              if (_openListKind != _ListKind.none) _listOverlay(gutter),
            ],
          ),
        ),
      ),
    );
  }

  /// A small message that pops up at the edge of the picture.
  Widget _toast(Alignment at, Widget child) => Align(
    alignment: at,
    child: SafeArea(
      child: Padding(
        padding: EdgeInsets.all(_isTv ? 28 : 14),
        child: Entrance(
          offset: const Offset(0, -16),
          scaleFrom: 0.85,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: ShapeDecoration(
              color: const Color(0xD9222228),
              shape: Tok.shape(Tok.panelRadius, side: BorderSide(color: Colors.white.withValues(alpha: 0.25))),
            ),
            child: child,
          ),
        ),
      ),
    ),
  );

  /// The show's photo, dimmed, until there is a picture.
  Widget _backdrop(Channel channel) => ColoredBox(
    color: Colors.black,
    child: channel.nowAt(DateTime.now().millisecondsSinceEpoch)?.photo.isNotEmpty ?? false
        ? Opacity(opacity: 0.4, child: ShowPicture(channel, sharp: true))
        : null,
  );

  static Widget _logo(Channel channel) => Cut(
    radius: 16,
    child: ColoredBox(color: Colors.black.withValues(alpha: 0.45), child: LogoPlate(channel)),
  );

  Widget _tuning(Channel channel, double gutter) {
    final screen = MediaQuery.sizeOf(context);
    final size = (screen.height * 0.4).clamp(120.0, 230.0);
    return Align(
      alignment: Alignment(0, screen.height < 480 ? -0.9 : -0.5),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: SignalRings(
          size: size,
          child: AnimatedSwitcher(
            duration: Motion.normal,
            switchInCurve: Motion.spring,
            transitionBuilder: (child, t) => FadeTransition(
              opacity: t.drive(CurveTween(curve: const Interval(0, 0.6))),
              child: ScaleTransition(scale: Tween(begin: 0.6, end: 1.0).animate(t), child: child),
            ),
            child: SizedBox(key: ValueKey(channel.id), width: size * 0.44, height: size * 0.3, child: _logo(channel)),
          ),
        ),
      ),
    );
  }

  Widget _topBar(double gutter) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black.withValues(alpha: 0.7), Colors.transparent],
      ),
    ),
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, _isTv ? 28 : 10, gutter, 34),
        child: Row(
          children: [
            if (_showBack)
              Pressable(
                key: const ValueKey('phone-back-button'),
                focusNode: _backFocus,
                label: 'Back',
                radius: 24,
                onTap: _leave,
                builder: (context, focused) => Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.3),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                  ),
                  child: const Icon(CupertinoIcons.chevron_back, color: Tok.text, size: 22),
                ),
              ),
            const Spacer(),
            Text(
              _clockText(),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Tok.text),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _controlsPanel(AppState appState, Channel channel, PlayerState state, double gutter) {
    final favourite = appState.isFavourite(channel.id);
    final playing = state.status == PlayerStatus.playing;
    if (_isTv) return _tvPanel(channel, state, gutter, _buttons(appState, favourite, playing, state));
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Glass(
        radius: 36,
        shade: 0.5, // readable above any picture
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: Motion.normal,
                switchInCurve: Motion.curve,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, t) {
                  // The new channel comes from the side one moved to; the old one just fades.
                  final coming = child.key == ValueKey(channel.id);
                  return FadeTransition(
                    opacity: t,
                    child: SlideTransition(
                      position: Tween(begin: Offset(0, coming ? 0.4 * _direction : 0), end: Offset.zero).animate(t),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(key: ValueKey(channel.id), child: _details(channel, state)),
              ),
              const SizedBox(height: 14),
              _buttons(appState, favourite, playing, state),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buttons(AppState appState, bool favourite, bool playing, PlayerState state) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _isTv ? 8 : 10,
      children: [
        PillButton(
          small: _isTv,
          key: const ValueKey('play-pause-button'),
          focusNode: _playPauseFocus,
          label: playing ? 'Pause' : 'Play',
          round: true,
          icon: playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
          primary: true,
          onTap: _togglePlayPause,
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('favourite-button'),
          focusNode: _favouriteFocus,
          label: favourite ? 'Favourited' : 'Favourite',
          round: true,
          leading: (color) => Heart(filled: favourite, color: favourite ? Tok.live : color),
          onTap: _toggleFavourite,
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('channels-button'),
          focusNode: _channelsFocus,
          label: 'Channels',
          round: true,
          icon: CupertinoIcons.list_bullet,
          onTap: () => unawaited(_openChannels()),
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('last-button'),
          focusNode: _lastFocus,
          label: 'Last channel',
          round: true,
          icon: CupertinoIcons.arrow_right_arrow_left,
          onTap: _lastChannel,
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('quality-button'),
          focusNode: _qualityFocus,
          round: _isTv,
          label: 'Quality: ${appState.settings.quality.label}',
          icon: CupertinoIcons.slider_horizontal_3,
          onTap: () => _openList(_ListKind.quality),
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('sleep-button'),
          focusNode: _sleepFocus,
          label: _sleepLabel,
          round: true,
          selected: appState.sleepAt.value != null,
          icon: CupertinoIcons.moon_fill,
          onTap: () => _openList(_ListKind.sleep),
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('fit-fill-button'),
          focusNode: _fillFocus,
          label: _fill ? 'Fill' : 'Fit',
          round: true,
          icon: _fill ? CupertinoIcons.arrow_down_right_arrow_up_left : CupertinoIcons.arrow_up_left_arrow_down_right,
          onTap: _toggleFill,
        ),
        PillButton(
          small: _isTv,
          key: const ValueKey('number-button'),
          focusNode: _numberFocus,
          label: 'Channel number',
          round: true,
          icon: CupertinoIcons.number,
          onTap: () => unawaited(_editNumber()),
        ),
        if (state.audioTracks.length > 1)
          PillButton(
            small: _isTv,
            key: const ValueKey('audio-button'),
            focusNode: _audioFocus,
            label: 'Audio',
            round: true,
            icon: CupertinoIcons.music_note,
            onTap: () => _openList(_ListKind.audio),
          ),
        if (state.hasCaptions)
          PillButton(
            small: _isTv,
            key: const ValueKey('captions-button'),
            focusNode: _captionsFocus,
            label: 'Captions',
            round: true,
            icon: CupertinoIcons.captions_bubble,
            selected: state.captionsOn,
            onTap: _toggleCaptions,
          ),
      ],
    ),
  );

  /// A low strip that leaves the picture free: who is on beside the buttons, what is on below.
  Widget _tvPanel(Channel channel, PlayerState state, double gutter, Widget buttons) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs);
    final next = channel.nextAt(nowMs);
    final soft = Colors.white.withValues(alpha: 0.78);
    Widget line(String text, TextStyle style) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 24),
      child: Glass(
        radius: 24,
        shade: 0.68, // readable above any picture
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  SizedBox(width: 64, height: 38, child: _logo(channel)),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        line(channel.name, const TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700)),
                        line(_about(channel, state), TextStyle(fontSize: 12, color: soft)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 5,
                    child: Align(alignment: Alignment.centerRight, child: buttons),
                  ),
                ],
              ),
              if (now != null) ...[const SizedBox(height: 9), ProgressLine(now.progressAt(nowMs))],
              if (now != null || next != null) ...[
                const SizedBox(height: 7),
                Row(
                  children: [
                    if (now != null)
                      Expanded(
                        flex: 3,
                        child: line(
                          'Now: ${now.title}  ·  until ${_timeText(now.endMs)}',
                          const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    if (now != null && next != null) const SizedBox(width: 20),
                    if (next != null)
                      Expanded(
                        flex: 2,
                        child: line(
                          'Next: ${next.title}  ·  ${_timeText(next.startMs)}',
                          TextStyle(fontSize: 13, color: soft),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _about(Channel channel, PlayerState state) => [
    channel.source.label,
    if (channel.number != null) 'Ch ${channel.number}',
    if (state.videoHeight > 0) '${state.videoHeight}p',
  ].join(' · ');

  /// Who is on, what is on and what comes next, on a phone.
  Widget _details(Channel channel, PlayerState state) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final now = channel.nowAt(nowMs);
    final next = channel.nextAt(nowMs);
    final soft = Colors.white.withValues(alpha: 0.72);
    final metadata = _about(channel, state);
    Widget line(String text, String time, TextStyle style) => Row(
      children: [
        Expanded(
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
        const SizedBox(width: 12),
        Text(time, style: TextStyle(fontSize: 13, color: soft)),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(width: 78, height: 44, child: _logo(channel)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: Tok.text,
                    ),
                  ),
                  Text(
                    metadata,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: soft),
                  ),
                ],
              ),
            ),
            if (state.status == PlayerStatus.playing) ...[
              const SizedBox(width: 12),
              const LiveBars(size: 15),
              const SizedBox(width: 7),
              const Text(
                'Live',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Tok.live),
              ),
            ],
          ],
        ),
        if (now != null) ...[
          const SizedBox(height: 12),
          line(
            'Now: ${now.title}',
            '${_timeText(now.startMs)}–${_timeText(now.endMs)}',
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Tok.text),
          ),
          const SizedBox(height: 7),
          ProgressLine(now.progressAt(nowMs)),
        ],
        if (next != null) ...[
          const SizedBox(height: 7),
          line('Next: ${next.title}', _timeText(next.startMs), TextStyle(fontSize: 13, color: soft)),
        ],
      ],
    );
  }

  Widget _errorPanel(PlayerState state, double gutter) {
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 24),
        child: Entrance(
          offset: const Offset(0, -24),
          scaleFrom: 0.94,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.all(20),
            decoration: ShapeDecoration(
              color: const Color(0xEB222228),
              shape: Tok.shape(Tok.panelRadius, side: BorderSide(color: Colors.white.withValues(alpha: 0.25))),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.protected)
                  const Icon(CupertinoIcons.lock_fill, color: Tok.text, size: 30)
                else
                  const Icon(CupertinoIcons.exclamationmark_triangle, color: Tok.live, size: 34),
                const SizedBox(height: 10),
                Text(
                  state.error ?? 'This channel is not playing.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, height: 1.35, color: Tok.text),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    PillButton(
                      key: const ValueKey('try-again-button'),
                      focusNode: _tryAgainFocus,
                      label: state.protected ? 'Watch' : 'Try again',
                      icon: state.protected ? CupertinoIcons.play_fill : CupertinoIcons.arrow_clockwise,
                      primary: true,
                      onTap: () {
                        _poke();
                        _swallow(state.protected ? _controller.watchInBrowser() : _controller.retry());
                      },
                    ),
                    PillButton(
                      key: const ValueKey('next-channel-button'),
                      focusNode: _nextFocus,
                      label: 'Next channel',
                      icon: CupertinoIcons.forward_end_fill,
                      onTap: _nextChannel,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _listOverlay(double gutter) {
    final options = _options(_openListKind);
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeList,
              child: Entrance(
                offset: Offset.zero,
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.6), child: const SizedBox.expand()),
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Entrance(
                  key: ValueKey('${_openListKind.name}-list'),
                  offset: const Offset(0, 30),
                  scaleFrom: 0.92,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                    decoration: ShapeDecoration(
                      color: const Color(0xEB222228),
                      shape: Tok.shape(Tok.panelRadius, side: BorderSide(color: Colors.white.withValues(alpha: 0.25))),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(switch (_openListKind) {
                          _ListKind.quality => 'Quality',
                          _ListKind.sleep => 'Sleep timer',
                          _ => 'Audio',
                        }, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Tok.text)),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 320),
                          child: ListView(
                            shrinkWrap: true,
                            children: [
                              for (final (i, o) in options.indexed)
                                if (i < _listFocusNodes.length)
                                  _listRow(
                                    key: ValueKey(o.key),
                                    label: o.label,
                                    selected: o.selected,
                                    focusNode: _listFocusNodes[i],
                                    onTap: o.onTap,
                                  ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _listRow({
    required Key key,
    required String label,
    required bool selected,
    required FocusNode focusNode,
    required VoidCallback onTap,
  }) {
    return Pressable(
      key: key,
      focusNode: focusNode,
      selected: selected,
      label: label,
      onTap: onTap,
      builder: (context, focused) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: focused ? 0.2 : 0),
          borderRadius: BorderRadius.circular(Tok.radius),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, color: Tok.text),
              ),
            ),
            if (selected) const Icon(CupertinoIcons.checkmark_alt, color: Tok.text, size: 20),
          ],
        ),
      ),
    );
  }
}
