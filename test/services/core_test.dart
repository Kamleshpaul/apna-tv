import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('my_tv_test'));
  tearDown(() => dir.delete(recursive: true));

  test('settings survive a save and load', () async {
    final store = Store(dir);
    await store.save(AppSettings(
      favourites: const ['sam:1'],
      numbers: const {'sam:1': 5},
      quality: Quality.medium,
      hideAdult: false,
      playlists: const [Playlist(name: 'Mine', url: 'http://a/b.m3u')],
    ));
    final s = await store.load();
    expect(s.quality, Quality.medium);
    expect(s.hideAdult, false);
    expect(s.favourites, ['sam:1']);
    expect(s.numbers, {'sam:1': 5});
    expect(s.playlists.single.name, 'Mine');
  });

  test('quick saves end with the last one', () async {
    final store = Store(dir);
    await Future.wait([for (var i = 0; i < 20; i++) store.save(AppSettings(recent: ['$i']))]);
    expect((await store.load()).recent, ['19']);
  });

  test('an unreadable settings file is kept and defaults are used', () async {
    await File('${dir.path}/settings.json').writeAsString('{oops');
    expect((await Store(dir).load()).hideAdult, true);
    expect(File('${dir.path}/settings.corrupt.json').existsSync(), true);
  });

  test('downloads fall back to the next address, then to the old copy', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var up = true;
    server.listen((r) {
      if (!up || r.uri.path == '/bad') r.response.statusCode = 500;
      r.response.write('data');
      r.response.close();
    });
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';
    final net = Net(dir);
    final path = await net.cached('x', ['$base/bad', '$base/good'], const Duration(hours: 1));
    expect(await File(path).readAsString(), 'data');
    up = false;
    expect(await net.cached('x', ['$base/good'], Duration.zero), path);
    await expectLater(net.cached('y', ['$base/good'], Duration.zero), throwsA(isA<HttpException>()));
    expect(File('${dir.path}/y.tmp').existsSync(), false);
  });

  test('two loads at once share one download', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var hits = 0;
    server.listen((r) {
      hits++;
      r.response.write('data');
      r.response.close();
    });
    addTearDown(() => server.close(force: true));
    final net = Net(dir);
    final url = 'http://127.0.0.1:${server.port}/';
    final paths = await Future.wait([
      for (var i = 0; i < 3; i++) net.cached('z', [url], const Duration(hours: 1), force: true),
    ]);
    expect(paths.toSet().length, 1);
    expect(hits, 1);
    await net.cached('z', [url], const Duration(hours: 1), force: true);
    expect(hits, 2);
  });

  test('now and next', () {
    const c = Channel(id: 'a', source: Source.samsung, name: 'A', url: 'http://a', programmes: [
      Programme('One', 0, 100),
      Programme('Two', 100, 200),
    ]);
    expect(c.nowAt(100)!.title, 'Two');
    expect(c.nextAt(50)!.title, 'Two');
    expect(c.nowAt(200), null);
    expect(c.programmes.first.progressAt(25), 0.25);
  });
}
