import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/services/channel_check.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';
import 'package:my_tv/services/transfer.dart';

Channel channel(String id, {String group = 'News', Source source = Source.iptvOrg, String? url}) =>
    Channel(id: id, source: source, name: 'Name $id', url: url ?? 'http://x/$id', group: group);

/// Gives a playlist to a real [AppState].
class _Net extends Net {
  _Net(super.dir);
  @override
  Future<String> cached(String name, List<String> urls, Duration maxAge, {bool force = false}) async {
    final file = File('${cacheDir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final (name, group) in [('One', 'News'), ('Two', 'Kids'), ('Three', 'Movies')])
          '#EXTINF:-1 group-title="$group",$name\nhttp://x/$name.m3u8',
      ].join('\n'),
    );
    return file.path;
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync());
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 30)); // settings on their way to the disk
    dir.deleteSync(recursive: true);
  });

  List<String> shown(List<Channel> all, AppSettings s) => [for (final c in visibleChannels(all, s)) c.id];

  test('hidden and dead channels are left out, failing ones come last in their source', () {
    final all = [channel('s', source: Source.samsung), channel('a'), channel('b'), channel('c'), channel('d')];
    const settings = AppSettings(
      hidden: ['c'],
      failures: {'a': (count: 1, lastMs: 0), 'b': (count: 3, lastMs: 0), 's': (count: 2, lastMs: 0)},
    );
    expect(shown(all, settings), ['s', 'd', 'a']);
    expect(shown(all, settings.copyWith(hideBroken: false)), ['s', 'd', 'a', 'b']);
    expect(shown(all, settings.copyWith(favourites: ['b'])), ['s', 'd', 'a', 'b']);
  });

  test('kids mode keeps what is for children', () {
    final all = [
      channel('news'),
      channel('a', group: 'Kids'),
      channel('b', group: 'Animation'),
      const Channel(id: 'c', source: Source.jio, name: 'Pogo Hindi', url: 'x', group: 'Entertainment'),
      const Channel(id: 'd', source: Source.jio, name: 'Nickelback Live', url: 'x', group: 'Music'),
    ];
    expect(shown(all, const AppSettings(kids: true)), ['a', 'b', 'c']);
  });

  test('settings survive the disk; a backup has no PIN and changes nothing of this device', () {
    const settings = AppSettings(
      favourites: ['a'],
      numbers: {'a': 7},
      hidden: ['h'],
      failures: {'f': (count: 2, lastMs: 5)},
      reminders: [Reminder(channelId: 'a', title: 'Show', startMs: 9)],
      kids: true,
      pin: '1234',
    );
    final read = AppSettings.fromJson(jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>);
    expect(jsonEncode(read.toJson()), jsonEncode(settings.toJson()));
    expect(read.failures['f'], (count: 2, lastMs: 5));

    final text = jsonEncode(settings.toBackup());
    expect(text, isNot(contains('1234')));
    final other = const AppSettings(
      favourites: ['z'],
      pin: '9',
      failures: {'q': (count: 1, lastMs: 1)},
    ).restored(jsonDecode(text) as Map<String, dynamic>);
    expect((other.numbers['a'], other.hidden.single), (7, 'h'));
    expect(other.favourites, ['a']);
    expect((other.pin, other.kids, other.failures.keys.single), ('9', false, 'q'));
  });

  test('a failure counts only when the internet works, and playing clears it', () async {
    final state = AppState(
      net: _Net(dir),
      store: Store(dir),
      isTv: true,
      settings: const AppSettings(
        samsungEnabled: false,
        iptvEnabled: false,
        playlists: [Playlist(name: 'P', url: 'http://p')],
      ),
    );
    addTearDown(state.dispose);
    await state.refresh();
    final [one, two, three] = state.channels;
    state.channelFailed(one);
    expect(state.settings.failures, isEmpty); // maybe the internet is down
    state.channelPlayed(two);
    expect(state.settings.failures[one.id]?.count, 1);
    expect(state.channels.last.name, 'One');
    state.channelFailed(one); // trying again at once is no new failure
    expect(state.settings.failures[one.id]?.count, 1);
    state.channelPlayed(one);
    expect(state.settings.failures, isEmpty);
    expect(state.channels.first.name, 'One');

    state.hide(three);
    expect((state.channels.length, state.byId(three.id), state.hiddenChannels.single.name), (2, null, 'Three'));
    state.showAgain([three.id]);
    expect(state.channels.length, 3);
    state.setKids(true, pin: '1111');
    expect(state.channels.single.name, 'Two');
  });

  test('a reminder comes due and is forgotten', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final state = AppState(
      net: _Net(dir),
      store: Store(dir),
      isTv: true,
      settings: AppSettings(
        reminders: [Reminder(channelId: 'x', title: 'Long ago', startMs: now - 3600000)],
      ),
    );
    addTearDown(state.dispose);
    expect(state.due.value, null);
    expect(state.settings.reminders, isEmpty);
    final c = channel('x');
    final show = Programme('Soon', now + 250, now + 60000);
    expect(state.toggleReminder(c, show), true);
    expect((state.isReminded(c, show), state.due.value), (true, null));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(state.due.value?.title, 'Soon');
    expect(state.settings.reminders, isEmpty);
  });

  test('the check tells living channels from dead ones', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.statusCode = switch (r.uri.path) {
        '/gone.m3u8' => 404,
        '/busy.m3u8' => 503,
        _ => 200,
      };
      r.response.write(r.uri.path == '/page.m3u8' ? '<html>' : '#EXTM3U');
      await r.response.close();
    });
    final at = 'http://127.0.0.1:${server.port}';
    final progress = <double>[];
    final found = await checkAll([
      for (final name in ['good', 'gone', 'busy', 'page']) channel(name, url: '$at/$name.m3u8'),
      channel('nobody', url: 'http://127.0.0.1:1/x.m3u8'),
      channel('rtmp', url: 'rtmp://x/y'),
    ], progress.add);
    expect(found, {
      'good': Answer.plays,
      'gone': Answer.dead,
      'busy': Answer.slow,
      'page': Answer.dead,
      'nobody': Answer.dead,
    });
    expect(progress.last, 1);
  });

  test('nothing is said about the channels when the internet goes during the check', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    var asked = 0;
    server.listen((r) async {
      if (++asked > 10) return r.response.detachSocket(writeHeaders: false).then((s) => s.destroy());
      r.response.write('#EXTM3U');
      await r.response.close();
    });
    final found = await checkAll([
      for (var i = 0; i < 40; i++) channel('c$i', url: 'http://127.0.0.1:${server.port}/$i.m3u8'),
    ], (_) {});
    expect(found, isEmpty);
  });

  test('a backup goes to the device that knows the code, and to no other', () async {
    final sender = await BackupSender.start({
      'favourites': ['a'],
    }, port: 45987);
    addTearDown(sender.stop);
    Future<Object?> get(String code) => receiveBackup(code, hosts: ['127.0.0.1'], port: 45987);
    expect(await get('0000'), null);
    expect(await get(sender.code), {
      'favourites': ['a'],
    });
    await sender.sent;
    for (var i = 0; i < 5; i++) {
      await get('0000');
    }
    expect(await get(sender.code), null); // closed after too many guesses
  });
}
