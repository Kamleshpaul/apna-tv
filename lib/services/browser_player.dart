import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'jio/jio_relay.dart';
import 'mac_window.dart';
import 'tv_player.dart' show onMac, onWindows;

typedef BrowserCommand = Object? Function(String command, String value);

/// Plays copy-protected JioTV channels on a Mac or a Windows computer, whose players have no Widevine.
/// A page of [JioRelay] does have it: on Windows inside the app's window, in Edge's engine
/// (windows/runner/web_player.cpp), and on a Mac in a window of Chrome that lies over the app.
/// Android has Widevine itself and never gets here.
class BrowserPlayer {
  BrowserPlayer._();

  static const _host = MethodChannel('my_tv/window');
  static Process? _window;
  static bool _inside = false;

  /// Only the newest wish counts when channels are changed quickly.
  static int _turn = 0;
  @visibleForTesting
  static int get turn => _turn;

  /// How a browser is started; tests put their own here.
  @visibleForTesting
  static Future<Process> Function(String program, List<String> arguments) start = Process.start;

  /// The page asked for another channel and is waiting for its address.
  static Completer<String>? _waiting;

  /// Does what is asked on the page that is open. True means that another channel is on its way;
  /// anything else is told to the page.
  static BrowserCommand? onCommand;

  /// Lets [JioRelay] hand out the page.
  static void setUp() {
    JioRelay.page = answer;
    AppLifecycleListener(
      onExitRequested: () async {
        await close();
        return AppExitResponse.exit;
      },
    );
  }

  static const _changes = {'next', 'previous', 'open', 'last', 'tune', 'again'};

  @visibleForTesting
  static Future<(String, List<int>)?> answer(String name) async {
    if (RegExp(r'^do-([a-z]+)(?:~(.*))?-(\d+)$').firstMatch(name) case final asked?) {
      (String, List<int>) json(Object? told) =>
          ('application/json; charset=utf-8', utf8.encode(jsonEncode(told ?? {})));
      if (asked[3] != '$_turn') return json(null); // a page that is already on its way out
      final command = asked[1]!, value = Uri.decodeComponent(asked[2] ?? '');
      if (command == 'fullscreen') {
        if (onWindows) unawaited(_host.invokeMethod<void>('fullscreen'));
        return json(null);
      }
      if (command == 'back' || command == 'closed') {
        unawaited(close()); // first, as a covered app doesn't draw and so can't leave a page
        scheduleMicrotask(() => onCommand?.call(command, value));
        return json(null);
      }
      if (!_changes.contains(command)) return json(onCommand?.call(command, value));
      _waiting?.complete('');
      final waiting = _waiting = Completer();
      final told = onCommand?.call(command, value);
      if (told != true) {
        if (identical(_waiting, waiting)) _waiting = null;
        return json(told);
      }
      final address = await waiting.future.timeout(const Duration(seconds: 25), onTimeout: () => '');
      if (identical(_waiting, waiting)) _waiting = null;
      return json({if (address.isNotEmpty) 'open': address});
    }
    if (RegExp(r'^inter-[4-7]00\.ttf$').hasMatch(name)) {
      return ('font/ttf', await _asset('assets/fonts/I${name.substring(1)}'));
    }
    return switch (name) {
      'watch' => ('text/html; charset=utf-8', await _asset('assets/browser/watch.html')),
      'shaka.js' => ('text/javascript; charset=utf-8', await _asset('assets/browser/shaka.js')),
      'icons.js' => (
        'text/javascript; charset=utf-8',
        utf8.encode('const ICONS = ${jsonEncode(_icons.map((name, icon) => MapEntry(name, icon.codePoint)))};'),
      ),
      'icons.ttf' => ('font/ttf', await _asset('packages/cupertino_icons/assets/CupertinoIcons.ttf')),
      _ => null,
    };
  }

  /// The signs of the player's own buttons. Named here, they also stay in the font when the app is built.
  static const _icons = {
    'back': CupertinoIcons.chevron_back,
    'play': CupertinoIcons.play_fill,
    'pause': CupertinoIcons.pause_fill,
    'heart': CupertinoIcons.heart,
    'heartFull': CupertinoIcons.heart_fill,
    'list': CupertinoIcons.list_bullet,
    'last': CupertinoIcons.arrow_right_arrow_left,
    'quality': CupertinoIcons.slider_horizontal_3,
    'sleep': CupertinoIcons.moon_fill,
    'fit': CupertinoIcons.arrow_up_left_arrow_down_right,
    'fill': CupertinoIcons.arrow_down_right_arrow_up_left,
    'number': CupertinoIcons.number,
    'audio': CupertinoIcons.music_note,
    'captions': CupertinoIcons.captions_bubble,
    'check': CupertinoIcons.checkmark_alt,
    'warning': CupertinoIcons.exclamationmark_triangle,
    'again': CupertinoIcons.arrow_clockwise,
    'next': CupertinoIcons.forward_end_fill,
  };

  static Future<Uint8List> _asset(String name) async => Uint8List.sublistView(await rootBundle.load(name));

  /// The page that plays [channel], or null when it isn't a protected channel of the relay.
  @visibleForTesting
  static Uri? pageFor(Channel channel, {int turn = 0, bool inside = false}) {
    final video = Uri.parse(channel.url);
    if (channel.licenseUrl == null || video.host != '127.0.0.1' || video.pathSegments.length < 3) return null;
    final own = video.pathSegments.take(2);
    return Uri(
      scheme: 'http',
      host: video.host,
      port: video.port,
      pathSegments: [...own, 'watch'],
      fragment: Uri(
        queryParameters: {
          'name': channel.name,
          'base': '/${own.join('/')}/',
          'video': '${video.path}${video.hasQuery ? '?${video.query}' : ''}',
          'turn': '$turn',
          if (inside) 'inside': '1',
        },
      ).query,
    );
  }

  static bool canPlay(Channel channel) => pageFor(channel) != null;

  /// Browsers with Widevine, by name, in the order they are tried.
  @visibleForTesting
  static List<(String, String)> places(Map<String, String> env, {required bool mac}) => mac
      ? [
          for (final (name, app) in [
            ('Chrome', 'Google Chrome'),
            ('Edge', 'Microsoft Edge'),
            ('Brave', 'Brave Browser'),
          ])
            for (final root in ['', env['HOME'] ?? '']) (name, '$root/Applications/$app.app/Contents/MacOS/$app'),
        ]
      : [
          for (final (name, path) in [
            ('Chrome', r'Google\Chrome\Application\chrome.exe'),
            ('Edge', r'Microsoft\Edge\Application\msedge.exe'),
          ])
            for (final root in ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA'])
              if (env[root] case final dir?) (name, '$dir\\$path'),
        ];

  /// Opens [channel], in place of the last one. Throws a text for the user when there is nothing to play it with.
  static Future<void> open(Channel channel) async {
    final turn = ++_turn;
    if (_waiting case final waiting?) {
      _waiting = null;
      return waiting.complete(pageFor(channel, turn: turn, inside: _inside)!.fragment);
    }
    await _shut();
    final data = (await getApplicationSupportDirectory()).path;
    if (turn != _turn) return;
    if (onWindows) {
      try {
        _inside = true;
        await _host.invokeMethod<void>('web_open', {
          'url': '${pageFor(channel, turn: turn, inside: true)}',
          'folder': p.join(data, 'webview'),
        });
        return;
      } on PlatformException catch (e) {
        debugPrint('WebView2: ${e.message}');
        if (turn != _turn) return;
        _inside = false; // Windows without WebView2; a browser may do
      }
    }
    final browser = places(
      Platform.environment,
      mac: Platform.isMacOS,
    ).where((b) => File(b.$2).existsSync()).firstOrNull;
    if (browser == null) throw 'This channel is copy-protected. To watch it here, install Google Chrome.';
    final over = onMac && Platform.isMacOS ? macWindow() : null;
    final window = await start(browser.$2, [
      '--app=${pageFor(channel, turn: turn)}',
      // A profile of its own: the window can be closed from here and the user's own tabs are left alone.
      '--user-data-dir=${p.join(data, 'browser')}',
      if (over == null)
        '--window-size=1280,748'
      else ...[
        '--window-position=${over.x},${over.y}',
        '--window-size=${over.width},${over.height}',
        if (over.full) '--start-fullscreen',
      ],
      '--autoplay-policy=no-user-gesture-required',
      '--no-first-run',
      '--no-default-browser-check',
      '--hide-crash-restore-bubble',
    ]);
    // Unread output would stop the browser at some point.
    window.stdout.drain<void>().ignore();
    window.stderr.drain<void>().ignore();
    if (turn != _turn) return _end(window);
    _window = window;
    if (Platform.isMacOS) keepMacAwake(true);
  }

  /// Closes the page. With [unlessWaiting] it stays while it waits for its next channel.
  static Future<void> close({bool unlessWaiting = false}) {
    if (unlessWaiting && _waiting != null) return Future.value();
    _turn++;
    _waiting?.complete('');
    _waiting = null;
    return _shut();
  }

  static Future<void> _shut() async {
    final window = _window, inside = _inside;
    _window = null;
    _inside = false;
    if (inside) await _host.invokeMethod<void>('web_close');
    if (window == null) return;
    if (Platform.isMacOS) keepMacAwake(false);
    await _end(window);
  }

  static Future<void> _end(Process window) async {
    if (!window.kill()) return;
    try {
      await window.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      window.kill(ProcessSignal.sigkill);
    }
  }
}
