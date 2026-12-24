import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'jio/jio_relay.dart';
import 'mac_window.dart';
import 'tv_player.dart' show onMac, onWindows;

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

  /// Hears `next`, `previous`, `again`, `back` and `closed` from the page that is open.
  static void Function(String command)? onCommand;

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

  @visibleForTesting
  static Future<(String, List<int>)?> answer(String name) async {
    const text = 'text/plain; charset=utf-8';
    if (RegExp(r'^do-([a-z]+)-(\d+)$').firstMatch(name) case final asked?) {
      if (asked[2] != '$_turn') return (text, const <int>[]); // a page that is already on its way out
      final command = asked[1]!;
      switch (command) {
        case 'fullscreen':
          if (onWindows) unawaited(_host.invokeMethod<void>('fullscreen'));
        case 'next' || 'previous' || 'again':
          _waiting?.complete('');
          final waiting = _waiting = Completer();
          scheduleMicrotask(() => onCommand?.call(command));
          final address = await waiting.future.timeout(const Duration(seconds: 25), onTimeout: () => '');
          if (identical(_waiting, waiting)) _waiting = null;
          return (text, utf8.encode(address));
        case 'back' || 'closed':
          unawaited(close()); // first, as a covered app doesn't draw and so can't leave a page
          scheduleMicrotask(() => onCommand?.call(command));
      }
      return (text, const <int>[]);
    }
    return switch (name) {
      'watch' => ('text/html; charset=utf-8', await _asset('watch.html')),
      'shaka.js' => ('text/javascript; charset=utf-8', await _asset('shaka.js')),
      _ => null,
    };
  }

  static Future<Uint8List> _asset(String name) async =>
      Uint8List.sublistView(await rootBundle.load('assets/browser/$name'));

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
