import 'dart:async';
import 'dart:convert';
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

  static const _latest = 'https://api.github.com/repos/Kamleshpaul/apna-tv/releases/latest';
  static const _app = MethodChannel('my_tv/app');

  late final Future<String> version = _app.invokeMethod<String>('version').then((v) => v ?? '');

  bool _installing = false;

  File get _file => File(p.join(dir.path, 'update.apk'));

  /// Null when the installed app is the newest. Throws when GitHub can't be asked.
  Future<AppUpdate?> check() async {
    if (!_installing && await _file.exists()) await _file.delete(); // from the last update
    final reply = await _http
        .get(Uri.parse(_latest), headers: {'accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 20));
    if (reply.statusCode == 404) return null; // nothing released yet
    if (reply.statusCode != 200) throw HttpException('HTTP ${reply.statusCode}');
    final json = jsonDecode(utf8.decode(reply.bodyBytes));
    if (json is! Map) throw const FormatException('Not a release');
    final newest = '${json['tag_name']}'.replaceFirst('v', '');
    if (!isNewer(newest, await version)) return null;
    final start = 'ApnaTV-${isTv ? 'tv' : 'mobile'}-';
    for (final file in json['assets'] as List? ?? const []) {
      if (file case {'name': final String name, 'browser_download_url': final String url, 'size': final int size}
          when name.startsWith(start) && name.endsWith('.apk')) {
        return AppUpdate(version: newest, url: Uri.parse(url), size: size);
      }
    }
    return null;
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
