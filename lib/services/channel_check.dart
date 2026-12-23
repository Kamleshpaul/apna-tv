import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart';

/// What a channel's server said: it plays, it took too long, or there is nothing there.
enum Answer { plays, slow, dead }

/// Asks the servers of [channels], many at a time. Channels that can't be asked are left out. Servers
/// that gave no answer are asked twice, and nothing is known when the internet is gone at the end.
Future<Map<String, Answer>> checkAll(List<Channel> channels, void Function(double) onProgress) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final found = <String, Answer>{};
  final silent = <String>{};
  Future<void> ask(List<Channel> channels, double from, double to) async {
    var next = 0, done = 0;
    Future<void> worker() async {
      while (next < channels.length) {
        final channel = channels[next++];
        final uri = Uri.tryParse(channel.url);
        if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
          found[channel.id] = await _ask(client, uri, channel.headers, () => silent.add(channel.id));
        }
        onProgress(from + (to - from) * ++done / channels.length);
      }
    }

    await Future.wait([for (var i = 0; i < 24; i++) worker()]);
  }

  List<Channel> having(Answer answer) => [
    for (final c in channels)
      if (found[c.id] == answer) c,
  ];

  try {
    await ask(channels, 0, 0.9);
    await ask([...having(Answer.dead).where((c) => silent.contains(c.id))], 0.9, 1);
    final again = having(Answer.plays).take(8).toList();
    await ask(again, 1, 1);
    if (again.every((c) => found[c.id] != Answer.plays)) return {};
  } finally {
    client.close(force: true);
  }
  return found;
}

Future<Answer> _ask(HttpClient client, Uri uri, Map<String, String> headers, void Function() onSilence) async {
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
    }().timeout(const Duration(seconds: 10));
  } on TimeoutException {
    return Answer.slow;
  } on SocketException catch (e) {
    // Only what is certain counts: a server that can't be reached now may be back in an hour.
    if (!RegExp('host lookup|refused', caseSensitive: false).hasMatch(e.message)) return Answer.slow;
    onSilence();
    return Answer.dead;
  } catch (_) {
    onSilence();
    return Answer.dead; // no such server, or nothing in the answer
  } finally {
    request?.abort();
  }
}
