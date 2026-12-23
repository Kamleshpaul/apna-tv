import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// A release newer than the installed app.
class AppUpdate {
  const AppUpdate({required this.version, required this.url, required this.size});
  final String version;
  final Uri url;
  final int size;
}

/// Finds new releases on GitHub and hands their APK to Android, which asks the user and checks that
/// it is signed with the same key.
class Updater {
  Updater({required this.isTv, required this.dir, http.Client? client}) : _http = client ?? http.Client();
  final bool isTv;
  final Directory dir;
  final http.Client _http;

  /// The website and not GitHub's API, which stops answering after 60 questions an hour from one
  /// internet connection, often shared with others.
  static const _releases = 'https://github.com/Kamleshpaul/apna-tv/releases';
  static const _app = MethodChannel('my_tv/app');

  late final Future<String> version = _app.invokeMethod<String>('version').then((v) => v ?? '');

  bool _installing = false;

  File get _file => File(p.join(dir.path, 'update.apk'));

  /// Null when the installed app is the newest. Throws when GitHub can't be asked.
  Future<AppUpdate?> check() async {
    if (!_installing && await _file.exists()) await _file.delete(); // from the last update
    // Sends us on to …/releases/tag/v0.1.2, or to …/releases when there is none yet.
    final ask = http.Request('HEAD', Uri.parse('$_releases/latest'))..followRedirects = false;
    final reply = await _http.send(ask).timeout(const Duration(seconds: 20));
    await reply.stream.drain<void>();
    if (reply.statusCode ~/ 100 != 3) throw HttpException('HTTP ${reply.statusCode}');
    final tag = RegExp(r'/releases/tag/([^/?#]+)$').firstMatch(reply.headers['location'] ?? '')?[1];
    if (tag == null) return null;
    final newest = tag.replaceFirst('v', '');
    if (!isNewer(newest, await version)) return null;
    final url = Uri.parse('$_releases/download/$tag/ApnaTV-${isTv ? 'tv' : 'mobile'}-$newest.apk');
    final file = await _http.head(url).timeout(const Duration(seconds: 20));
    if (file.statusCode == 404) return null; // still being built
    final size = int.tryParse(file.headers['content-length'] ?? '');
    if (file.statusCode != 200 || size == null) throw HttpException('HTTP ${file.statusCode}');
    return AppUpdate(version: newest, url: url, size: size);
  }

  /// Compares versions like 0.1.10 and 0.1.9 part by part.
  static bool isNewer(String a, String b) {
    List<int> parts(String v) => [for (final part in v.split(RegExp('[.+-]')).take(3)) int.tryParse(part) ?? 0];
    final (x, y) = (parts(a), parts(b));
    for (var i = 0; i < 3; i++) {
      final (m, n) = (i < x.length ? x[i] : 0, i < y.length ? y[i] : 0);
      if (m != n) return m > n;
    }
    return false;
  }

  /// Downloads [update], telling [onProgress] how much is there (0–1), and starts installing it. The
  /// app is closed when that works, so this only comes back with an error.
  Future<void> install(AppUpdate update, void Function(double) onProgress) async {
    _installing = true;
    try {
      await _install(update, onProgress);
    } finally {
      _installing = false;
    }
  }

  Future<void> _install(AppUpdate update, void Function(double) onProgress) async {
    final reply = await _http.send(http.Request('GET', update.url)).timeout(const Duration(seconds: 25));
    if (reply.statusCode != 200) throw HttpException('HTTP ${reply.statusCode}');
    await dir.create(recursive: true);
    final sink = _file.openWrite();
    var got = 0;
    try {
      await for (final part in reply.stream.timeout(const Duration(seconds: 30))) {
        sink.add(part);
        got += part.length;
        onProgress((got / update.size).clamp(0, 1));
      }
    } finally {
      await sink.close();
    }
    if (got != update.size) throw const HttpException('the download was cut short');
    await _app.invokeMethod<void>('install', _file.path);
  }
}
