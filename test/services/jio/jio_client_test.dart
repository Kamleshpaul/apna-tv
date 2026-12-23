import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_tv/models/models.dart';
import 'package:my_tv/services/jio/jio_account.dart';
import 'package:my_tv/services/jio/jio_client.dart';

import 'fake_jio.dart';

const _profile = {
  'lbCookie': '3',
  'sessionAttributes': {'user': {'subscriberId': 'S1', 'unique': 'U1', 'uid': 'ID1'}},
};

Matcher _error(String text) => throwsA(isA<JioError>().having((e) => e.message, 'message', contains(text)));

void main() {
  late FakeJio fake;
  setUp(() => fake = FakeJio());

  group('sign-in', () {
    test('the number is sent encoded and the tokens are kept', () async {
      fake
        ..json('/loginotp/send', {})
        ..json('/loginotp/verify', {'authToken': 'A', 'refreshToken': 'R', 'ssoToken': 'O', ..._profile});
      final vault = MemoryVault();
      final jio = client(fake, vault);
      await jio.sendCode('9876543210');
      final sent = fake.seen.single;
      expect(jsonDecode(sent.body), {'number': base64.encode(utf8.encode('+919876543210'))});
      expect(await jio.verifyCode('9876543210', '123456'), true);
      expect(await jio.signedIn(), true);

      final again = await client(fake, vault).account();
      expect((again.access, again.sso, again.subscriber, again.balancer), ('A', 'O', 'S1', '3'));
      expect(again.device, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(again.device, sent.headers['deviceid']);
      expect('$again', isNot(contains('A,')));
    });

    test('too many devices', () async {
      fake
        ..json('/loginotp/verify', {'data': {'tempToken': 'T', ..._profile}})
        ..json('/expireallusers', {'data': {'authToken': 'A', 'refreshToken': 'R', 'ssoToken': 'O'}});
      final jio = client(fake, MemoryVault());
      expect(await jio.verifyCode('9876543210', '1'), false);
      expect(await jio.signedIn(), false);
      await jio.signOutOthers();
      expect(fake.to('/expireallusers').single.headers['temptoken'], 'T');
      expect((await jio.account()).unique, 'U1');
      await expectLater(jio.signOutOthers(), _error('new code'));
    });

    test('errors are sentences, never web pages', () async {
      fake.routes['/loginotp/send'] = (_) => http.Response('<html>down</html>', 503);
      fake.json('/loginotp/verify', {'message': 'Wrong OTP'}, status: 400);
      final jio = client(fake, MemoryVault());
      await expectLater(jio.sendCode('9876543210'), _error("JioTV didn't send a code (error 503)."));
      await expectLater(jio.verifyCode('9876543210', '1'), _error('Wrong OTP'));
    });

    test('signing out forgets the tokens but not the device', () async {
      final vault = MemoryVault(account().encode());
      final jio = client(fake, vault);
      await jio.signOut();
      expect(jsonDecode(fake.to('/logout').single.body)['refreshToken'], 'RT');
      expect(await jio.signedIn(), false);
      expect(JioAccount.decode(vault.saved!).device, 'd' * 16);
    });

    test('an unreadable vault means signed out', () async {
      expect(await client(fake, MemoryVault('{oops')).signedIn(), false);
    });
  });

  group('renewal', () {
    test('only what is due, and only once at a time', () async {
      fake
        ..json('/refreshtoken', {'data': {'authToken': 'A2'}})
        ..json('/loginotp/refresh', {'ssoToken': 'O2'});
      final vault = MemoryVault(account(accessAt: nowSeconds - 7000).encode());
      final jio = client(fake, vault);
      await Future.wait([jio.freshAccount(), jio.freshAccount(), jio.freshAccount()]);
      expect(fake.to('/refreshtoken').length, 1);
      expect(fake.to('/loginotp/refresh'), isEmpty);
      final kept = JioAccount.decode(vault.saved!);
      expect((kept.access, kept.refresh, kept.accessAt), ('A2', 'RT', nowSeconds));
    });

    test('follows the expiry written in the token', () async {
      String token(int end) => 'x.${base64Url.encode(utf8.encode('{"exp":$end}')).replaceAll('=', '')}.y';
      fake.json('/refreshtoken', {'authToken': 'A2'});
      for (final (end, renewals) in [(nowSeconds + 60, 1), (nowSeconds + 6000, 0)]) {
        fake.seen.clear();
        final a = account(accessAt: nowSeconds - 99999).withAccess(token(end), '', nowSeconds - 99999);
        await client(fake, MemoryVault(a.encode())).freshAccount();
        expect(fake.to('/refreshtoken').length, renewals);
      }
    });

    test('a refused token ends the session and says so', () async {
      fake.json('/refreshtoken', {'message': 'Invalid refresh token'}, status: 400);
      final vault = MemoryVault(account(accessAt: 0).encode());
      final jio = client(fake, vault);
      final reasons = <String>[];
      jio.onSessionEnded = reasons.add;
      expect((await jio.freshAccount()).signedIn, false);
      expect(reasons.single, contains('another device'));
      expect(vault.saved, isNot(contains('RT')));
    });

    test("a fault on Jio's side keeps the session", () async {
      fake.json('/refreshtoken', {'message': 'token expired'}, status: 502);
      final jio = client(fake, MemoryVault(account(accessAt: 0).encode()));
      expect((await jio.freshAccount()).signedIn, true);
    });
  });

  test('channels: both lists joined, hidden ones left out, in order', () async {
    fake.routes['/getMobileChannelList/get/'] = (r) => http.Response(
      jsonEncode({
        'result': r.headers.containsKey('ssotoken')
            ? [
                {'channel_id': 143, 'channel_name': 'Zed', 'channelCategoryId': 12, 'channelLanguageId': '1', 'channel_order': '2', 'isHD': true, 'logoUrl': 'Z.png'},
                {'channel_id': '9', 'channel_name': 'Hidden', 'isHidden': 'true'},
              ]
            : [
                {'channel_id': '143', 'channel_name': 'Copy'},
                {'channel_id': 6, 'channel_name': 'Beta', 'channel_order': 1, 'channelLanguageId': 8},
              ],
      }),
      200,
    );
    final [beta, zed] = await client(fake, MemoryVault(account().encode())).channels();
    expect((beta.id, beta.region, beta.group), ('jio:6', 'Tamil', 'Other'));
    expect((zed.name, zed.region, zed.group, zed.number, zed.isHd), ('Zed', 'Hindi', 'News', 2, true));
    expect(zed.logo, endsWith('/images/Z.png'));
  });

  test('channels: a total failure gives the reason', () async {
    fake.routes['/getMobileChannelList/get/'] = (_) => http.Response('', 503);
    await expectLater(client(fake, MemoryVault(account().encode())).channels(), _error('503'));
  });

  test('guide: the next day is added when today runs out', () async {
    final ms = now.millisecondsSinceEpoch;
    fake.routes['/getepg/get'] = (r) => http.Response(
      jsonEncode({
        'epg': r.url.queryParameters['offset'] == '0'
            ? [
                {'showname': 'Over', 'startEpoch': ms - 9000, 'endEpoch': ms - 1000},
                {
                  'showname': 'Late', 'startEpoch': ms - 1000, 'endEpoch': '${ms + 60000}', //
                  'episodePoster': 'epgdata/w.jpg', 'assets': {'3:4': {'program': 'epgdata/t.jpg'}},
                },
                {'showname': 'Bad', 'startEpoch': 5},
              ]
            : [{'showname': 'Next', 'startEpoch': ms + 60000, 'endEpoch': ms + 120000}],
      }),
      200,
    );
    final guide = await client(fake, MemoryVault()).guide(const [Channel(id: 'jio:5', source: Source.jio, name: '', url: '')]);
    final [late, next] = guide['jio:5']!;
    expect((late.title, next.title), ('Late', 'Next'));
    expect(late.photo, endsWith('/dare_images/shows/epgdata/w.jpg'));
    expect(late.poster, endsWith('/dare_images/shows/epgdata/t.jpg'));
    expect((next.photo, next.poster), ('', ''));
  });

  group('stream', () {
    test('asks again after renewing a refused token', () async {
      fake
        ..json('/refreshtoken', {'authToken': 'A2'})
        ..routes['/geturl'] = (r) => r.headers['accesstoken'] == 'A2'
            ? http.Response('{"result":"https://c.jio.com/bpk-tv/x/i.m3u8?__hdnea__=st=1~acl=/*"}', 200)
            : http.Response('', 419);
      final s = await client(fake, MemoryVault(account().encode())).stream('143');
      expect(s.token, 'st=1~acl=/*');
      expect(s.licence, null);
      final asked = fake.to('/geturl').last;
      expect(Uri.splitQueryString(asked.body), {'channel_id': '143', 'stream_type': 'Seek', 'begin': '20261223T100000', 'srno': '20261223'});
      expect(asked.headers['channelid'], '143');
    });

    test('plan and sign-in problems are explained', () async {
      fake.json('/geturl', {'code': 3012, 'message': 'No eligible plans found'}, status: 403);
      await expectLater(client(fake, MemoryVault(account().encode())).stream('1'), _error("isn't part of your Jio plan"));
      await expectLater(client(fake, MemoryVault()).stream('1'), _error('Sign in to JioTV'));
    });

    test('chooses between the plain and the protected stream', () {
      const mpd = {'result': 'https://c/bpk-tv/x/i.mpd', 'key': 'https://l/licence'};
      JioStream pick(Map json) => JioClient.parseStream(json);
      expect(pick({'bitrates': {'auto': 'https://c/bpk-tv/x/i.m3u8'}, 'mpd': mpd}).url.path, '/bpk-tv/x/i.m3u8');
      expect(pick({'bitrates': {'auto': 'https://c/bpk-tv/x/i.m3u8'}, 'mpd': mpd, 'isDRM': true}).url.path, '/bpk-tv/x/i.mpd');
      final p = pick({'result': 'https://c/bpk-tv/x/Fallback/i.m3u8?hdnea=t', 'mpd': mpd});
      expect((p.url.path, '${p.licence}', p.token), ('/bpk-tv/x/i.mpd', 'https://l/licence?hdnea=t', 't'));
      expect(pick({'mpd': {'auto': 'https://c/a.mpd', 'result': 'https://c/b.mpd'}}).url.path, '/a.mpd');
      expect(() => pick({}), _error('no stream'));
    });
  });
}
