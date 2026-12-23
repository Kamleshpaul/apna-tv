import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../core/models.dart';
import '../core/net.dart';

// On its own, so that only these three strings are sent to the other isolate.
Future<List<Channel>> _parseFile(String path, String url, String name) =>
    Isolate.run(() => parseM3u(utf8.decode(File(path).readAsBytesSync(), allowMalformed: true), url, name));

/// The channels of the user's own playlists. One that fails only adds a warning.
Future<Catalog> fetchPlaylists(Net net, List<Playlist> playlists, {bool force = false}) async {
  final loaded = await Future.wait([
    for (final p in playlists)
      () async {
        try {
          final file = 'playlist-${base64Url.encode(utf8.encode(p.url)).replaceAll('=', '')}';
          // File systems stop at 255 characters; the end of an address is what differs.
          final name = file.length > 180 ? file.substring(file.length - 180) : file;
          final path = await net.cached(name, [p.url], const Duration(hours: 6), force: force);
          final channels = await _parseFile(path, p.url, p.name);
          return (channels, channels.isEmpty ? '${p.name}: no channels in this playlist' : null);
        } catch (e) {
          return (const <Channel>[], '${p.name}: ${Net.describe(e)}');
        }
      }(),
  ]);
  return Catalog(
    channels: [for (final (channels, _) in loaded) ...channels],
    regions: [for (final p in playlists) Region(p.name, p.name)],
    warnings: [for (final (_, warning) in loaded) ?warning],
  );
}

final _attribute = RegExp(r'([\w-]+)="([^"]*)"');

/// Reads the playlist [text]. Ids are made of the playlist's address and the channel's own id
/// (or address), so favourites survive a reload.
List<Channel> parseM3u(String text, String playlistUrl, String playlistName) {
  final channels = <Channel>[];
  final used = <String, int>{};
  // What the lines above an address said about it.
  Map<String, String> about = {};
  var title = '';
  var headers = <String, String>{};

  for (final line in const LineSplitter().convert(text.replaceAll('\uFEFF', '')).map((l) => l.trim())) {
    if (line.startsWith('#EXTINF:')) {
      about = {for (final m in _attribute.allMatches(line)) m[1]!.toLowerCase(): m[2]!.trim()};
      final rest = line.replaceAll(_attribute, '');
      title = rest.contains(',') ? rest.substring(rest.indexOf(',') + 1).trim() : '';
      headers = {};
    } else if (line.startsWith('#EXTGRP:')) {
      about.putIfAbsent('group-title', () => line.substring(8).trim());
    } else if (line.startsWith('#EXTVLCOPT:')) {
      _addHeader(headers, line.substring(11));
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      // Some lists put headers behind the address: `http://…|Referer=…&User-Agent=…`
      final [address, ...options] = line.split('|');
      for (final option in options.expand((o) => o.split('&'))) {
        _addHeader(headers, option, encoded: true);
      }
      final uri = Uri.tryParse(address.trim());
      if (uri != null && uri.isScheme('http') || uri != null && uri.isScheme('https')) {
        String or(String key, String other) => (about[key] ?? '').isEmpty ? other : about[key]!;
        final url = address.trim();
        final key = or('tvg-id', url);
        final copy = used[key] = (used[key] ?? 0) + 1;
        final name = title.isNotEmpty ? title : or('tvg-name', uri.host);
        channels.add(
          Channel(
            id: 'm3u:$playlistUrl#$key${copy > 1 ? '#$copy' : ''}',
            source: Source.playlist,
            name: name,
            url: url,
            logo: or('tvg-logo', ''),
            group: or('group-title', 'General'),
            region: playlistName,
            number: int.tryParse(or('tvg-chno', '')),
            isHd: RegExp(r'\b(HD|FHD|UHD|4K|1080p?|720p?)\b', caseSensitive: false).hasMatch(name),
            headers: headers,
          ),
        );
      }
      about = {};
      title = '';
      headers = {};
    }
  }
  return channels;
}

void _addHeader(Map<String, String> headers, String option, {bool encoded = false}) {
  final at = option.indexOf('=');
  if (at < 1) return;
  final name = switch (option.substring(0, at).trim().toLowerCase()) {
    'http-referrer' || 'http-referer' || 'referrer' || 'referer' => 'Referer',
    'http-user-agent' || 'user-agent' => 'User-Agent',
    'http-origin' || 'origin' => 'Origin',
    _ => null,
  };
  var value = option.substring(at + 1).trim();
  if (encoded) {
    try {
      value = Uri.decodeComponent(value);
    } catch (_) {
      // Not encoded after all.
    }
  }
  if (name != null && value.isNotEmpty) headers[name] = value;
}
