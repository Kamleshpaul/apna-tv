import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';

import 'fake_jio.dart';

void main() {
  late FakeJio fake;
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    final ms = DateTime.now().millisecondsSinceEpoch;
    fake = FakeJio()
      ..json('/getMobileChannelList/get/', {'result': [{'channel_id': 143, 'channel_name': 'Zed'}]})
      ..json('/getepg/get', {'epg': [{'showname': 'Show', 'startEpoch': ms - 1000, 'endEpoch': ms + 9999999}]});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  AppState state({bool signedIn = true, int? accessAt}) => AppState(
    net: Net(dir),
    store: Store(dir),
    isTv: false,
    jio: client(fake, MemoryVault(signedIn ? account(accessAt: accessAt).encode() : null)),
    settings: const AppSettings(samsungEnabled: false, iptvEnabled: false),
  );

  test('signed in: channels with their guide', () async {
    final s = state();
    await s.refresh();
    await pumpEventQueue();
    expect(s.jioSignedIn, true);
    expect(s.channels.single.nowAt(DateTime.now().millisecondsSinceEpoch)?.title, 'Show');
    fake.seen.clear();
    await s.ensureGuide(s.channels.single);
    expect(fake.seen, isEmpty, reason: 'its guide is already known');
    await s.jioSignOut();
    expect((s.jioSignedIn, s.channels.length), (false, 0));
  });

  test('a schedule that runs out is asked for again, but not all the time', () async {
    final ms = DateTime.now().millisecondsSinceEpoch;
    fake.json('/getepg/get', {'epg': [{'showname': 'Old', 'startEpoch': ms - 1000, 'endEpoch': ms + 60000}]});
    final s = state();
    await s.refresh();
    await pumpEventQueue();
    expect(s.channels.single.programmes.last.title, 'Old');
    fake.json('/getepg/get', {'epg': [{'showname': 'New', 'startEpoch': ms - 1000, 'endEpoch': ms + 9999999}]});
    await s.loadGuide(s.channels);
    expect(s.channels.single.programmes.last.title, 'New');
    fake.json('/getepg/get', {'epg': <Object>[]});
    fake.seen.clear();
    await s.loadGuide(s.channels);
    expect(fake.seen, isEmpty);
  });

  test('signed out: JioTV is not asked for anything', () async {
    final s = state(signedIn: false);
    await s.refresh();
    expect((s.channels.length, s.warnings.length, fake.seen.length), (0, 0, 0));
  });

  test('a session ended by JioTV removes the channels and says why', () async {
    final s = state(accessAt: 0);
    fake.json('/refreshtoken', {}, status: 401);
    await s.refresh();
    await pumpEventQueue();
    expect((s.jioSignedIn, s.channels.length), (false, 0));
    expect(s.warnings.single, contains('another device'));
  });

  test('a failed reload keeps the channels and gives the reason', () async {
    final s = state();
    await s.refresh();
    fake.routes['/getMobileChannelList/get/'] = (_) => http.Response(jsonEncode({}), 503);
    await s.refresh();
    expect(s.channels.length, 1);
    expect(s.warnings.single, contains('503'));
  });

  test('own channel numbers: taken from others, kept on reload, reset', () async {
    fake.json('/getMobileChannelList/get/', {
      'result': [
        {'channel_id': 1, 'channel_name': 'A', 'channel_order': 101},
        {'channel_id': 2, 'channel_name': 'B', 'channel_order': 102},
        {'channel_id': 3, 'channel_name': 'C', 'channel_order': 103},
      ],
    });
    final s = state();
    await s.refresh();
    List<int?> numbers() => [for (final id in [1, 2, 3]) s.byId('jio:$id')!.number];
    expect(numbers(), [101, 102, 103]);
    s.setNumber(s.byId('jio:1')!, 5);
    expect(numbers(), [5, 102, 103]);
    s.setNumber(s.byId('jio:2')!, 103);
    expect(numbers(), [5, 103, null], reason: 'the original owner gives way');
    s.setNumber(s.byId('jio:3')!, 5);
    expect(numbers(), [101, 103, 5], reason: 'a number has one owner');
    await s.refresh();
    expect(numbers(), [101, 103, 5]);
    s.setNumber(s.byId('jio:2')!, null);
    expect(numbers(), [101, 102, 5]);
    s.clearNumbers();
    expect(numbers(), [101, 102, 103]);
    await pumpEventQueue();
  });
}
