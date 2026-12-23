import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;

/// Downloads with a disk cache. Run the parsing of large files in an isolate.
class Net {
  Net(this.cacheDir);
  final Directory cacheDir;
  final _inFlight = <String, Future<String>>{};

  /// The path of a fresh-enough copy of [urls] (tried in order), cached as [name].
  /// When every address fails an older copy is used; with none, the last error is thrown.
  /// Calls for the same [name] at the same time share one download.
  Future<String> cached(String name, List<String> urls, Duration maxAge, {bool force = false}) =>
      _inFlight[name] ??= _cached(name, urls, maxAge, force).whenComplete(() {
        _inFlight.remove(name);
      });

  Future<String> _cached(String name, List<String> urls, Duration maxAge, bool force) async {
    final file = File(p.join(cacheDir.path, name));
    final exists = await file.exists();
    if (!force && exists && DateTime.now().difference(await file.lastModified()) < maxAge) return file.path;
    Object error = StateError('No address for $name');
    for (final url in urls) {
      // A server out of reach must not keep the next address, or the older copy, waiting for long.
      final client = IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 7));
      final tmp = File('${file.path}.tmp');
      try {
        final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 25));
        if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
        await tmp.parent.create(recursive: true);
        final sink = tmp.openWrite();
        try {
          await sink.addStream(res.stream.timeout(const Duration(seconds: 30)));
        } finally {
          await sink.close();
        }
        await tmp.rename(file.path);
        return file.path;
      } catch (e) {
        error = e;
        if (await tmp.exists()) await tmp.delete();
      } finally {
        client.close();
      }
    }
    if (exists) return file.path;
    throw error;
  }

  /// A short readable reason for a failed request.
  static String describe(Object e) => switch (e) {
    TimeoutException() => 'the server took too long to answer',
    SocketException() || http.ClientException() => "couldn't connect",
    HttpException() => 'the server refused (${e.message})',
    FormatException() => 'the data was not readable',
    _ => 'something went wrong',
  };
}
