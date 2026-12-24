import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Keeps logos and pictures of shows on disk. The package's own cache holds 200 of them, fewer than
/// one source has channels, so that scrolling through a list deleted and downloaded them again and again.
CacheManager pictureCache({int most = 1500}) =>
    CacheManager(Config(DefaultCacheManager.key, maxNrOfCacheObjects: most, fileService: PictureService()));

/// Ten pictures are downloaded at a time. A server that doesn't answer must not hold one of those places for long.
class PictureService extends FileService {
  PictureService({http.Client? client, this.patience = const Duration(seconds: 12)})
    : _client = client ?? IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 6));
  final http.Client _client;
  final Duration patience;

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final request = http.Request('GET', Uri.parse(url))..headers.addAll(headers ?? const {});
    final reply = await _client.send(request).timeout(patience);
    return _Picture(
      http.StreamedResponse(
        reply.stream.timeout(patience),
        reply.statusCode,
        contentLength: reply.contentLength,
        request: reply.request,
        headers: reply.headers,
      ),
    );
  }
}

class _Picture extends HttpGetResponse {
  _Picture(super.reply);

  /// JioTV lets its logos expire after an hour, but they hardly ever change.
  @override
  DateTime get validTill {
    final week = DateTime.now().add(const Duration(days: 7));
    final told = super.validTill;
    return told.isAfter(week) ? told : week;
  }
}
