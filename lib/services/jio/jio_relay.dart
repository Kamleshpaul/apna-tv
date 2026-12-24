import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'jio_client.dart';

/// A small server on this device that stands between the video player and JioTV.
///
/// The player only knows how to open an address, while JioTV wants the account's headers and a
/// changing pass on every playlist, piece of video, key and licence. So the player is given
/// `http://127.0.0.1:<port>/<secret>/<channel>/<host>/<path>`. As the rest of the path is the real
/// one, relative addresses inside playlists come back here by themselves.
class JioRelay {
  JioRelay(this._client, this._http);

  final JioClient _client;
  final http.Client _http;
  HttpServer? _server;

  /// Files of the page that plays protected channels in a browser: type and content. Only set on computers.
  static Future<(String, List<int>)?> Function(String name)? page;
  Future<HttpServer>? _starting;
  final _feeds = <String, _Feed>{};

  /// Keeps other apps on the device from using the relay.
  final String _secret = [for (var i = 0; i < 4; i++) Random.secure().nextInt(1 << 32).toRadixString(36)].join();

  /// Addresses of the stream and its licence for the player.
  Future<(Uri, Uri?)> serve(String channel, JioStream stream) async {
    final server = _server ??= await (_starting ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..then((s) => s.listen(_answer, onError: (_) {})));
    _feeds.remove(channel);
    _feeds[channel] = _Feed(channel, stream);
    while (_feeds.length > 3) {
      _feeds.remove(_feeds.keys.first);
    }
    final base = 'http://127.0.0.1:${server.port}${_prefix(channel)}';
    final query = stream.url.hasQuery ? '?${stream.url.query}' : '';
    return (
      Uri.parse('$base/${stream.url.host}${stream.url.path}$query'),
      stream.licence == null ? null : Uri.parse('$base/licence'),
    );
  }

  String _prefix(String channel) => '/$_secret/$channel';

  Future<void> close() async => _server?.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final out = request.response;
    try {
      final parts = RegExp(r'^/([^/]+)/([^/]+)/([^/]+)(/.*)?$').firstMatch(request.uri.path);
      final feed = _feeds[parts?[2]];
      if (parts == null || parts[1] != _secret || feed == null) {
        out.statusCode = HttpStatus.notFound;
      } else if (parts[3] == 'licence') {
        await _licence(feed, request);
      } else if (parts[4] == null ? await page?.call(parts[3]!) : null case (final type, final content)?) {
        out
          ..headers.set('content-type', type)
          ..contentLength = content.length
          ..add(content);
      } else if (feed.trusts(parts[3]!)) {
        await _media(feed, parts[3]!, parts[4] ?? '/', request);
      } else {
        out.statusCode = HttpStatus.forbidden;
      }
    } catch (e) {
      debugPrint('JioTV relay: ${e.runtimeType}');
      try {
        out.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // Part of the answer was already sent; closing it makes the player ask again.
      }
    }
    try {
      await out.close();
    } catch (_) {
      // The player hung up, as it does on every channel change.
    }
  }

  Future<void> _media(_Feed feed, String host, String path, HttpRequest request) async {
    var reply = await _fetch(feed, host, path, request);
    if ((reply.statusCode == 401 || reply.statusCode == 403) && await _renew(feed)) {
      unawaited(reply.stream.drain<void>().catchError((_) {}));
      reply = await _fetch(feed, host, path, request);
    }
    final newToken = JioClient.tokenIn(reply.headers['set-cookie'] ?? '');
    if (newToken.isNotEmpty) feed.token = newToken;

    final out = request.response..statusCode = reply.statusCode;
    if (reply.headers['location'] case final to?) {
      out.headers.set('location', _local(feed, host, to));
    }
    final type = reply.headers['content-type'] ?? '';
    if (type.isNotEmpty) out.headers.set('content-type', type);

    final isHls = path.endsWith('.m3u8') || type.contains('mpegurl');
    final isDash = path.endsWith('.mpd') || type.contains('dash+xml');
    if (reply.statusCode == 200 && (isHls || isDash)) {
      final text = utf8.decode(await reply.stream.toBytes(), allowMalformed: true);
      final body = utf8.encode(isHls ? _rewriteHls(feed, host, text) : _rewriteDash(feed, host, text));
      out
        ..contentLength = body.length
        ..add(body);
      return;
    }
    for (final name in const ['content-range', 'accept-ranges']) {
      if (reply.headers[name] case final value?) out.headers.set(name, value);
    }
    out.contentLength = reply.contentLength ?? -1;
    out.bufferOutput = false;
    await out.addStream(reply.stream.timeout(const Duration(seconds: 30)));
  }

  static final _isMedia = RegExp(r'\.(ts|m3u8|aac|mp4|m4s|mpd|vtt)$', caseSensitive: false);

  Future<http.StreamedResponse> _fetch(_Feed feed, String host, String path, HttpRequest request) async {
    // Pieces of video carry on the playlist's own question marks and the latest pass.
    final asked = request.uri.query.isEmpty ? feed.stream.url.query : request.uri.query;
    final query = [
      ...asked.split('&').where((p) => p.isNotEmpty && !p.contains('hdnea')),
      if (feed.token.isNotEmpty) '__hdnea__=${feed.token}',
    ].join('&');
    final scheme = host == feed.stream.url.host ? feed.stream.url.scheme : 'https';
    final account = await _client.account();
    final isKey = path.toLowerCase().contains('key') && !_isMedia.hasMatch(path);
    final upstream = http.Request('GET', Uri.parse('$scheme://$host$path${query.isEmpty ? '' : '?$query'}'))
      ..followRedirects = false
      ..headers.addAll({
        // Protected streams are guarded by their licence and take no account headers.
        if (feed.stream.licence == null)
          ..._client.identity(account, channel: feed.channel, serial: isKey ? '230203144000' : ''),
        'user-agent': JioClient.playerAgent,
        'accept': '*/*',
        'accept-encoding': 'identity',
        if (feed.token.isNotEmpty) 'cookie': '__hdnea__=${feed.token}',
        'range': ?request.headers.value('range'),
      });
    return _http.send(upstream).timeout(const Duration(seconds: 20));
  }

  /// A pass lasts a few hours. When JioTV stops accepting it, a new one keeps the channel playing.
  Future<bool> _renew(_Feed feed) => feed.renewing ??= () async {
    final last = feed.renewedAt;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 30)) return false;
    feed.renewedAt = DateTime.now();
    try {
      final token = (await _client.stream(feed.channel)).token;
      if (token.isEmpty) return false;
      feed.token = token;
      return true;
    } on JioError {
      return false;
    }
  }().whenComplete(() => feed.renewing = null);

  /// Asks for the right to play a protected channel. The player's request goes on unchanged.
  Future<void> _licence(_Feed feed, HttpRequest request) async {
    final challenge = await request.fold(BytesBuilder(copy: false), (all, part) => all..add(part));
    final cookies = <String>{};
    try {
      final head = await _http
          .send(
            http.Request('HEAD', feed.stream.url)
              ..headers.addAll({'user-agent': JioClient.playerAgent, 'cookie': '__hdnea__=${feed.token}'}),
          )
          .timeout(const Duration(seconds: 10));
      cookies.addAll([
        for (final c in head.headersSplitValues['set-cookie'] ?? const <String>[])
          if (c.contains('=')) c.split(';').first.trim(),
      ]);
    } catch (_) {
      // The licence server usually manages without them.
    }
    if (feed.token.isNotEmpty && !cookies.any((c) => c.startsWith('__hdnea__='))) {
      cookies.add('__hdnea__=${feed.token}');
    }
    final body = challenge.takeBytes();
    Future<http.Response> ask() async {
      final time = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp('[-:T]'), '').substring(2, 14);
      return http.Response.fromStream(
        await _http.send(
          http.Request('POST', feed.stream.licence!)
            ..headers.addAll({
              ..._client.identity(await _client.account(), channel: feed.channel, serial: '${time}000'),
              'user-agent': JioClient.playerAgent,
              'content-type': 'application/octet-stream',
              if (cookies.isNotEmpty) 'cookie': cookies.join('; '),
            })
            ..bodyBytes = body,
        ),
      ).timeout(const Duration(seconds: 20));
    }

    var reply = await ask();
    if (reply.statusCode == 401 || reply.statusCode == 419) {
      await _client.renewAccess();
      reply = await ask();
    }
    request.response
      ..statusCode = reply.statusCode
      ..contentLength = reply.bodyBytes.length
      ..add(reply.bodyBytes);
  }

  // Addresses with a host in them would go around the relay, so those are pointed back to it.
  // Other companies' servers (adverts) stay as they are and never see the account.

  String _local(_Feed feed, String host, String address) {
    final prefix = _prefix(feed.channel);
    if (address.startsWith('//')) return _local(feed, host, 'https:$address');
    if (address.startsWith('/')) return '$prefix/$host$address';
    final absolute = RegExp('^https?://([^/?#]+)(.*)\$').firstMatch(address);
    if (absolute == null || !feed.trusts(absolute[1]!)) return address;
    return '$prefix/${absolute[1]}${absolute[2]!.startsWith('/') ? '' : '/'}${absolute[2]}';
  }

  String _rewriteHls(_Feed feed, String host, String text) => const LineSplitter()
      .convert(text)
      .map(
        (line) => line.startsWith('#')
            ? line.replaceAllMapped(RegExp('URI="([^"]+)"'), (m) => 'URI="${_local(feed, host, m[1]!)}"')
            : line.trim().isEmpty
            ? line
            : _local(feed, host, line.trim()),
      )
      .join('\n');

  String _rewriteDash(_Feed feed, String host, String text) => text
      .replaceAllMapped(
        RegExp(r'(<BaseURL[^>]*>)\s*([^<]+?)\s*(</BaseURL>)'),
        (m) => '${m[1]}${_local(feed, host, m[2]!)}${m[3]}',
      )
      .replaceAllMapped(
        RegExp(r'\b(media|initialization|sourceURL|index)="([^"]+)"'),
        (m) => '${m[1]}="${_local(feed, host, m[2]!)}"',
      );
}

/// One channel being watched.
class _Feed {
  _Feed(this.channel, this.stream) : token = stream.token;
  final String channel;
  final JioStream stream;
  String token;
  DateTime? renewedAt;
  Future<bool>? renewing;

  bool trusts(String host) => host == stream.url.host || host.endsWith('.jio.com');
}
