import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/sources/iptv_org.dart';
import 'package:my_tv/services/sources/m3u.dart';
import 'package:my_tv/services/sources/samsung.dart';

void main() {
  group('Samsung', () {
    final json = {
      'slug': 'x-{id}',
      'headers': {'user-agent': 'UA', 'x-a': 'b'},
      'regions': {
        'us': {'channels': {'US1': {'name': 'Elsewhere'}}},
        'in': {
          'channels': {
            'B': {'name': 'Beta HD', 'chno': '20', 'group': 'News', 'programs': [[2000, 'Second'], [1000, 'First'], ['bad']]},
            'A': {'name': 'Alpha', 'chno': 3, 'url': 'http://a/x.m3u8', 'license_url': 'http://l'},
            'C': 'broken',
          },
        },
      },
    };

    test('Indian channels by number, with address, headers and schedule', () {
      final [a, b] = samsungChannels(json);
      expect((a.id, a.url, a.licenseUrl, a.isHd, a.region), ('sam:A', 'http://a/x.m3u8', 'http://l', false, 'IN'));
      expect((b.id, b.url, b.number, b.isHd, b.group), ('sam:B', 'https://jmp2.uk/x-B', 20, true, 'News'));
      expect(b.headers, {'User-Agent': 'UA', 'x-a': 'b'});
      expect([for (final p in b.programmes) (p.title, p.startMs, p.endMs)], [
        ('First', 1000000, 2000000),
        ('Second', 2000000, 5600000),
      ]);
    });

    test('reads the packed and the unpacked file', () async {
      for (final pack in [true, false]) {
        final dir = Directory.systemTemp.createTempSync();
        addTearDown(() => dir.deleteSync(recursive: true));
        final bytes = utf8.encode(jsonEncode(json));
        File('${dir.path}/samsung.json.gz').writeAsBytesSync(pack ? gzip.encode(bytes) : bytes);
        expect((await fetchSamsung(Net(dir))).channels.length, 2);
      }
    });
  });

  group('iptv-org', () {
    List<Channel> join({bool hideAdult = true, List<Map> streams = const []}) => iptvOrgChannels(
      hideAdult: hideAdult,
      categories: [{'id': 'news', 'name': 'News!'}],
      channels: [
        {'id': 'Z.in', 'name': 'Zed', 'country': 'IN', 'categories': ['news'], 'network': 'Net'},
        {'id': 'a.in', 'name': 'alpha', 'country': 'IN', 'categories': ['kids']},
        {'id': 'x.in', 'name': 'Adult', 'country': 'IN', 'is_nsfw': true},
        {'id': 'old.in', 'name': 'Old', 'country': 'IN', 'closed': '2020-01-01'},
        {'id': 'u.us', 'name': 'Abroad', 'country': 'US'},
      ],
      streams: [
        for (final id in ['Z.in', 'a.in', 'x.in', 'old.in', 'u.us']) {'channel': id, 'url': 'http://s/$id.ts', 'quality': '1080p'},
        ...streams,
      ],
      logos: [
        {'channel': 'Z.in', 'url': 'http://l/old', 'in_use': false},
        {'channel': 'Z.in', 'url': 'http://l/feed', 'in_use': true, 'feed': 'HD'},
        {'channel': 'Z.in', 'url': 'http://l/main', 'in_use': true},
      ],
    );

    test('the world list is read once, and again when it is newer', () async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      void write(String name, List<Map> rows) =>
          File('${dir.path}/iptv-org-$name.json').writeAsStringSync(jsonEncode(rows));
      write('channels', [{'id': 'Z.in', 'name': 'Zed', 'country': 'IN', 'categories': ['news'], 'network': 'Net'}]);
      write('streams', [{'channel': 'Z.in', 'url': 'http://s/z.m3u8', 'quality': '1080p', 'referrer': 'http://r'}]);
      write('logos', [{'channel': 'Z.in', 'url': 'http://l/z'}]);
      write('categories', [{'id': 'news', 'name': 'News!'}]);
      Future<List<Object?>> read() async {
        final [c] = (await fetchIptvOrg(Net(dir), hideAdult: true)).channels;
        return [c.id, c.source, c.name, c.url, c.description, c.logo, c.group, c.region, c.isHd, '${c.headers}'];
      }

      final first = await read();
      final streams = File('${dir.path}/iptv-org-streams.json');
      final at = streams.lastModifiedSync();
      streams
        ..writeAsStringSync('not read again')
        ..setLastModifiedSync(at);
      expect(await read(), first);
      write('streams', [{'channel': 'Z.in', 'url': 'http://s/new.m3u8'}]);
      streams.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
      expect((await read())[3], 'http://s/new.m3u8');
    });

    test('only open Indian channels, by name', () {
      final list = join();
      expect([for (final c in list) c.id], ['iptv:a.in', 'iptv:Z.in']);
      expect((list[1].group, list[1].logo, list[1].isHd, list[1].description), ('News!', 'http://l/main', true, 'Net'));
      expect(list[0].group, 'Kids');
      expect(join(hideAdult: false).length, 3);
    });

    test('takes the stream most likely to play', () {
      String pick(List<Map> more) => join(streams: more).last.url;
      expect(pick([{'channel': 'Z.in', 'url': 'http://s/z.m3u8?a=1', 'quality': '480p'}]), 'http://s/z.m3u8?a=1');
      expect(
        pick([
          {'channel': 'Z.in', 'url': 'http://s/1.m3u8', 'quality': '1080p', 'labels': ['Geo-blocked']},
          {'channel': 'Z.in', 'url': 'http://s/2.m3u8', 'quality': '480p', 'referrer': 'http://r'},
          {'channel': 'Z.in', 'url': 'http://s/3.m3u8', 'quality': '720p'},
        ]),
        'http://s/3.m3u8',
      );
    });
  });

  group('playlists', () {
    List<Channel> parse(String text) => parseM3u(text, 'http://list', 'Mine');

    test('details, quoted commas and headers', () {
      final [a, b] = parse('''
\uFEFF#EXTM3U
#EXTINF:-1 tvg-id="one" tvg-logo="http://l" group-title="News, more" tvg-chno="7",One, Two HD
#EXTVLCOPT:http-referrer=http://r
#EXTVLCOPT:http-user-agent=UA
http://s/1.m3u8

#EXTINF:-1,Plain
#EXTGRP:Films
https://s/2.ts|User-Agent=A%20B&Referer=http://q
'''.replaceAll('\n', '\r\n'));
      expect((a.name, a.group, a.logo, a.number, a.isHd, a.region), ('One, Two HD', 'News, more', 'http://l', 7, true, 'Mine'));
      expect(a.headers, {'Referer': 'http://r', 'User-Agent': 'UA'});
      expect((b.name, b.group, b.url), ('Plain', 'Films', 'https://s/2.ts'));
      expect(b.headers, {'Referer': 'http://q', 'User-Agent': 'A B'});
    });

    test('ids are unique and other addresses are skipped', () {
      final list = parse('#EXTINF:-1 tvg-id="a",A\nhttp://s/1\n#EXTINF:-1 tvg-id="a",A2\nhttp://s/2\nrtmp://no\nhttp://s/3');
      expect([for (final c in list) c.id], ['m3u:http://list#a', 'm3u:http://list#a#2', 'm3u:http://list#http://s/3']);
      expect(list.last.name, 's');
    });

    test('one bad playlist does not hide the others', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() async {
        await server.close(force: true);
        dir.deleteSync(recursive: true);
      });
      server.listen((r) {
        if (r.uri.path == '/bad') r.response.statusCode = 500;
        r.response.write(r.uri.path == '/empty' ? '#EXTM3U' : '#EXTINF:-1,A\nhttp://s/1');
        r.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final c = await fetchPlaylists(Net(dir), [
        Playlist(name: 'Bad', url: '$base/bad'),
        Playlist(name: 'Empty', url: '$base/empty'),
        Playlist(name: 'Good', url: '$base/good?${'x' * 300}'),
      ]);
      expect(c.channels.single.name, 'A');
      expect(c.warnings, ['Bad: the server refused (HTTP 500)', 'Empty: no channels in this playlist']);
    });
  });
}
