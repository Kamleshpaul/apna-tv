import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart';

/// What a channel's server said: it plays, it took too long, or there is nothing there.
enum Answer { plays, slow, dead }

/// Asks the servers of [channels], eight at a time. Channels that can't be asked are left out.
Future<Map<String, Answer>> checkAll(List<Channel> channels, void Function(double) onProgress) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  final found = <String, Answer>{};
  var next = 0, done = 0;
  Future<void> worker() async {
    while (next < channels.length) {
      final channel = channels[next++];
      final uri = Uri.tryParse(channel.url);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        found[channel.id] = await _ask(client, uri, channel.headers);
      }
      onProgress(++done / channels.length);
    }
  }

  try {
    await Future.wait([for (var i = 0; i < 8; i++) worker()]);
  } finally {
    client.close(force: true);
  }
  return found;
}

Future<Answer> _ask(HttpClient client, Uri uri, Map<String, String> headers) async {
  HttpClientRequest? request;
  try {
    return await () async {
      final asked = request = await client.getUrl(uri);
      asked.headers.set(HttpHeaders.userAgentHeader, 'okhttp/4.12.0');
      headers.forEach(asked.headers.set);
      final reply = await asked.close();
      if (reply.statusCode >= 400) return reply.statusCode >= 500 ? Answer.slow : Answer.dead;
      final first = await reply.first; // and no more: a stream has no end
      if (!uri.path.endsWith('.m3u8')) return Answer.plays;
      return utf8.decode(first, allowMalformed: true).contains('#EXT') ? Answer.plays : Answer.dead;
    }().timeout(const Duration(seconds: 12));
  } on TimeoutException {
    return Answer.slow;
  } catch (_) {
    return Answer.dead; // no such server, or nothing in the answer
  } finally {
    request?.abort();
  }
}
