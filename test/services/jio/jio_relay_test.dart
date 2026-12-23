import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_tv/models/models.dart';

import 'fake_jio.dart';

/// Plays the video player's part: opens what the relay hands out and follows its playlists.
void main() {
  late FakeJio fake;
  late http.Client player;

  setUp(() {
    HttpOverrides.global = null; // the test asks the relay over a real connection
    fake = FakeJio();
    player = http.Client();
  });
  tearDown(() => player.close());

  const channel = Channel(id: 'jio:143', source: Source.jio, name: 'Z', url: 'jio:143');
  Future<Channel> open(Map<String, Object> answer) {
    fake.json('/geturl', answer);
    return client(fake, MemoryVault(account().encode())).open(channel);
  }

  test('HLS: the whole chain goes through the relay with headers and pass', () async {
    fake.routes['/index.m3u8'] = (_) => http.Response(
      '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="https://tv.media.jio.com/key/9"\n#EXTINF:6,\nseg/1.ts\n'
      '/root/2.ts\nhttps://b.cdn.jio.com/3.ts?x=1\nhttps://ads.example.com/4.ts\n',
      200,
      headers: {'content-type': 'application/vnd.apple.mpegurl'},
    );
    fake.routes['/1.ts'] = (_) => http.Response.bytes([1, 2, 3], 200, headers: {'set-cookie': '__hdnea__=new; Path=/'});
    fake.routes['.ts'] = (_) => http.Response.bytes([9], 200);
    fake.routes['/key/9'] = (_) => http.Response.bytes(List.filled(16, 7), 200);

    final opened = await open({'result': 'https://a.cdn.jio.com/bpk-tv/z/index.m3u8?minrate=1&__hdnea__=old'});
    expect(opened.licenseUrl, null);
    final base = Uri.parse(opened.url);
    expect(base.host, '127.0.0.1');
    final lines = const LineSplitter().convert((await player.get(base)).body);
    final first = fake.to('/index.m3u8').single;
    expect(first.url.toString(), 'https://a.cdn.jio.com/bpk-tv/z/index.m3u8?minrate=1&__hdnea__=old');
    expect((first.headers['accesstoken'], first.headers['cookie']), ('AT', '__hdnea__=old'));

    expect((await player.get(base.resolve(lines[3]))).bodyBytes, [1, 2, 3]);
    expect(fake.seen.last.url.toString(), 'https://a.cdn.jio.com/bpk-tv/z/seg/1.ts?minrate=1&__hdnea__=old');
    await player.get(base.resolve(lines[4]));
    expect(fake.seen.last.url.toString(), 'https://a.cdn.jio.com/root/2.ts?minrate=1&__hdnea__=new');
    await player.get(base.resolve(lines[5]));
    expect(fake.seen.last.url.toString(), 'https://b.cdn.jio.com/3.ts?x=1&__hdnea__=new');
    expect(lines[6], 'https://ads.example.com/4.ts', reason: 'other companies never see the account');

    final key = RegExp('URI="([^"]+)"').firstMatch(lines[1])![1]!;
    expect((await player.get(base.resolve(key))).bodyBytes.length, 16);
    expect(fake.seen.last.headers['srno'], '230203144000');
  });

  test('DASH: addresses are pointed back, namespaces are not, and the licence is relayed', () async {
    fake.routes['.mpd'] = (r) => r.method == 'HEAD'
        ? http.Response('', 200, headers: {'set-cookie': 'a=1; Path=/'})
        : http.Response('<MPD xmlns="http://dashif.org/x"><BaseURL>https://b.cdn.jio.com/v/</BaseURL>'
              '<SegmentTemplate media="s-\$Number\$.m4s" initialization="/i.mp4"/></MPD>', 200);
    var refused = true;
    fake
      ..json('/refreshtoken', {'authToken': 'A2'})
      ..routes['/licence'] = (r) {
        if (refused) {
          refused = false;
          return http.Response('', 419);
        }
        return http.Response.bytes([5, 6], 200);
      };
    final opened = await open({
      'isDRM': true,
      'mpd': {'result': 'https://a.cdn.jio.com/z/i.mpd?hdnea=t', 'key': 'https://tv.media.jio.com/licence'},
    });
    final base = Uri.parse(opened.url);
    final text = (await player.get(base)).body;
    expect(fake.seen.last.headers.containsKey('accesstoken'), false);
    final prefix = base.path.split('/a.cdn').first;
    expect(text, contains('xmlns="http://dashif.org/x"'));
    expect(text, contains('<BaseURL>$prefix/b.cdn.jio.com/v/</BaseURL>'));
    expect(text, contains('media="s-\$Number\$.m4s" initialization="$prefix/a.cdn.jio.com/i.mp4"'));

    final licence = await player.post(Uri.parse(opened.licenseUrl!), body: [1, 0, 255]);
    expect(licence.bodyBytes, [5, 6]);
    final sent = fake.to('/licence').last;
    expect(sent.bodyBytes, [1, 0, 255]);
    expect((sent.headers['accesstoken'], sent.headers['cookie']), ('A2', 'a=1; __hdnea__=t'));
    expect(sent.headers['srno'], matches(RegExp(r'^\d{15}$')));
  });

  test('a pass that ran out is replaced without the player noticing', () async {
    fake.routes['.ts'] = (r) => http.Response('', r.url.query.contains('fresh') ? 200 : 403);
    fake.json('/geturl', {'result': 'https://a.cdn.jio.com/i.m3u8?__hdnea__=old'});
    final opened = await client(fake, MemoryVault(account().encode())).open(channel);
    fake.json('/geturl', {'result': 'https://a.cdn.jio.com/i.m3u8?__hdnea__=fresh'});
    final segment = Uri.parse(opened.url).resolve('1.ts');
    expect((await player.get(segment)).statusCode, 200);
    expect(fake.to('/geturl').length, 2);
  });

  test('refuses strangers and other hosts', () async {
    final opened = Uri.parse((await open({'result': 'https://a.cdn.jio.com/i.m3u8'})).url);
    final [secret, id, ...] = opened.pathSegments;
    final count = fake.seen.length;
    for (final (path, status) in [
      ('/wrong/$id/a.cdn.jio.com/i.m3u8', 404),
      ('/$secret/$id/evil-jio.com/i.m3u8', 403),
      ('/$secret/999/a.cdn.jio.com/i.m3u8', 404),
    ]) {
      expect((await player.get(opened.replace(path: path, query: ''))).statusCode, status, reason: path);
    }
    expect(fake.seen.length, count);
  });
}
