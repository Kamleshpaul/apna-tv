import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'jio/jio_relay.dart';

/// Plays copy-protected JioTV channels on a Mac or a Windows computer. The players there have no
/// Widevine, but Chrome and Edge do, so such a channel opens in a window of theirs. The page and the
/// video come from [JioRelay]. Android has Widevine itself and never gets here.
class BrowserPlayer {
  BrowserPlayer._();

  static Process? _window;

  /// Only the newest wish counts when channels are changed quickly.
  static int _turn = 0;

  /// Lets [JioRelay] hand out the page.
  static void setUp() => JioRelay.page = (name) async => switch (name) {
    'watch' => ('text/html; charset=utf-8', await _asset('watch.html')),
    'shaka.js' => ('text/javascript; charset=utf-8', await _asset('shaka.js')),
    _ => null,
  };

  static Future<Uint8List> _asset(String name) async =>
      Uint8List.sublistView(await rootBundle.load('assets/browser/$name'));

  /// The page that plays [channel], or null when it isn't a protected channel of the relay.
  @visibleForTesting
  static Uri? pageFor(Channel channel) {
    final video = Uri.parse(channel.url);
    if (channel.licenseUrl == null || video.host != '127.0.0.1' || video.pathSegments.length < 3) return null;
    return Uri(
      scheme: 'http',
      host: video.host,
      port: video.port,
      pathSegments: [...video.pathSegments.take(2), 'watch'],
      fragment: Uri(
        queryParameters: {'name': channel.name, 'video': '${video.path}${video.hasQuery ? '?${video.query}' : ''}'},
      ).query,
    );
  }

  static bool canPlay(Channel channel) => pageFor(channel) != null;

  /// Browsers with Widevine, by name, in the order they are tried.
  @visibleForTesting
  static List<(String, String)> places(Map<String, String> env, {required bool mac}) => mac
      ? [
          for (final name in ['Google Chrome', 'Microsoft Edge', 'Brave Browser'])
            for (final root in ['', env['HOME'] ?? ''])
              (name.split(' ')[name.startsWith('Brave') ? 0 : 1], '$root/Applications/$name.app/Contents/MacOS/$name'),
        ]
      : [
          for (final (name, path) in [
            ('Chrome', r'Google\Chrome\Application\chrome.exe'),
            ('Edge', r'Microsoft\Edge\Application\msedge.exe'),
          ])
            for (final root in ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA'])
              if (env[root] case final dir?) (name, '$dir\\$path'),
        ];

  /// The name and program of the browser to use.
  static (String, String)? find() =>
      places(Platform.environment, mac: Platform.isMacOS).where((b) => File(b.$2).existsSync()).firstOrNull;

  /// Opens [channel] in a window of [browser], in place of the last one.
  static Future<void> open(Channel channel, (String, String) browser) async {
    final turn = ++_turn;
    await _shut();
    // A profile of its own: the window can be closed from here and the user's own tabs are left alone.
    final profile = p.join((await getApplicationSupportDirectory()).path, 'browser');
    if (turn != _turn) return;
    final window = _window = await Process.start(browser.$2, [
      '--app=${pageFor(channel)}',
      '--user-data-dir=$profile',
      '--window-size=1280,748',
      '--autoplay-policy=no-user-gesture-required',
      '--no-first-run',
      '--no-default-browser-check',
      '--hide-crash-restore-bubble',
    ]);
    // Unread output would stop the browser at some point.
    window.stdout.drain<void>().ignore();
    window.stderr.transform(const Utf8Decoder(allowMalformed: true)).drain<void>().ignore();
    if (turn != _turn) await _shut();
  }

  static Future<void> close() {
    _turn++;
    return _shut();
  }

  static Future<void> _shut() async {
    final window = _window;
    _window = null;
    if (window == null || !window.kill()) return;
    await window.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () => window.kill(ProcessSignal.sigkill) ? 0 : 0,
    );
  }
}
