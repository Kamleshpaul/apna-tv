import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_tv/models/models.dart';
import 'package:my_tv/services/browser_player.dart';
import 'package:my_tv/services/jio/jio_client.dart';
import 'package:my_tv/services/jio/jio_relay.dart';
import 'package:my_tv/services/tv_player.dart';

import 'jio/fake_jio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  BrowserPlayer.start = (_, _) => throw StateError('no browser in tests');
  const locked = Channel(
    id: 'jio:9',
    source: Source.jio,
    name: 'Star & Co #1',
    url: 'http://127.0.0.1:81/secret/9/a.jio.com/z/i.mpd?hdnea=t&x=1',
    licenseUrl: 'http://127.0.0.1:81/secret/9/licence',
  );

  test('the page of a protected channel is on the relay and knows name and video', () {
    final page = BrowserPlayer.pageFor(locked)!;
    expect('${page.removeFragment()}', 'http://127.0.0.1:81/secret/9/watch');
    expect(Uri.splitQueryString(page.fragment), {
      'name': 'Star & Co #1',
      'base': '/secret/9/',
      'turn': '0',
      'video': '/secret/9/a.jio.com/z/i.mpd?hdnea=t&x=1',
    });
    expect(
      BrowserPlayer.canPlay(
        const Channel(id: 'a', source: Source.jio, name: 'a', url: 'http://127.0.0.1:81/s/9/h/i.m3u8'),
      ),
      isFalse,
    );
    expect(
      BrowserPlayer.canPlay(
        const Channel(
          id: 'a',
          source: Source.samsung,
          name: 'a',
          url: 'https://x.com/a/b/c.mpd',
          licenseUrl: 'https://x.com',
        ),
      ),
      isFalse,
    );
  });

  test('browsers are looked for where they are installed', () {
    expect(BrowserPlayer.places({'HOME': '/Users/a'}, mac: true).take(3), [
      ('Chrome', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),
      ('Chrome', '/Users/a/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),
      ('Edge', '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge'),
    ]);
    expect(BrowserPlayer.places({'ProgramFiles': r'C:\Program Files'}, mac: false), [
      ('Chrome', r'C:\Program Files\Google\Chrome\Application\chrome.exe'),
      ('Edge', r'C:\Program Files\Microsoft\Edge\Application\msedge.exe'),
    ]);
  });

  test('the relay hands out the page only when set up, and only with the secret', () async {
    HttpOverrides.global = null;
    addTearDown(() => JioRelay.page = null);
    final relay = JioRelay(client(FakeJio(), MemoryVault(account().encode())), FakeJio().http_);
    addTearDown(relay.close);
    final (video, _) = await relay.serve(
      '9',
      JioStream(url: Uri.parse('https://a.jio.com/i.mpd'), licence: Uri.parse('https://a.jio.com/l'), token: ''),
    );
    final page = video.replace(path: '/${video.pathSegments[0]}/9/watch');
    expect((await http.get(page)).statusCode, 403);
    JioRelay.page = (name) async => name == 'watch' ? ('text/html', utf8.encode('hello')) : null;
    expect((await http.get(page)).body, 'hello');
    expect((await http.get(page.replace(path: '/wrong/9/watch'))).statusCode, 404);
  });

  test('a page that waits for its next channel gets the address and stays; an old page is not heard', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(() => BrowserPlayer.onCommand = null);
    await BrowserPlayer.close();
    final turn = BrowserPlayer.turn;
    final heard = <String>[];
    BrowserPlayer.onCommand = (command, value) {
      heard.add('$command $value');
      return command == 'info' ? {'info': value} : true;
    };
    Object? told((String, List<int>)? reply) => jsonDecode(utf8.decode(reply!.$2));
    expect(told(await BrowserPlayer.answer('do-next-${turn - 1}')), isEmpty);
    expect(heard, isEmpty);

    final reply = BrowserPlayer.answer('do-next-$turn');
    await pumpEventQueue();
    expect(heard, ['next ']);
    expect(told(await BrowserPlayer.answer('do-info~m3u%3Aa%2F-b-$turn')), {'info': 'm3u:a/-b'});
    await BrowserPlayer.close(unlessWaiting: true);
    await BrowserPlayer.open(locked);
    final next = Uri.splitQueryString((told(await reply)! as Map)['open'] as String);
    expect((next['name'], next['turn']), ('Star & Co #1', '${turn + 1}'));

    final given = BrowserPlayer.answer('do-previous-${turn + 1}');
    await pumpEventQueue();
    await BrowserPlayer.close(); // the next channel is an ordinary one
    expect(told(await given), isEmpty);
  });

  for (final (platform, inBrowser) in [
    (TargetPlatform.macOS, true),
    (TargetPlatform.windows, true),
    (TargetPlatform.android, false),
  ]) {
    test('a protected channel on ${platform.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final sent = <String>[];
      final player = TvPlayerController(resolve: (_) async => locked);
      addTearDown(player.dispose);
      player.attachPlayer((method, [_]) async => sent.add(method));
      await player.open(locked, Quality.auto);
      await pumpEventQueue();
      expect(player.isProtected, inBrowser);
      expect(sent.contains('open'), !inBrowser);
      expect(player.value.status, inBrowser ? PlayerStatus.error : PlayerStatus.buffering);
      if (inBrowser) expect(player.value.error, isNotEmpty);
      expect(player.value.protected, inBrowser);
    });
  }
}
