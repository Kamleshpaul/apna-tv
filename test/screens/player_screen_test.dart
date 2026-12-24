import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/screens/player_screen.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';
import 'package:my_tv/services/tv_player.dart';
import 'package:my_tv/theme/theme.dart';
import 'package:my_tv/widgets/motion.dart';
import 'package:my_tv/widgets/pressable.dart';

/// Records every call and lets tests drive the reported state freely.
class FakeTvPlayerController extends TvPlayerController {
  final opens = <({Channel channel, Quality quality})>[];
  final qualities = <Quality>[];
  final fills = <bool>[];
  final audios = <int>[];
  final captions = <bool>[];
  int playCalls = 0;
  int pauseCalls = 0;
  int retryCalls = 0;
  int browserCalls = 0;

  @override
  Future<void> watchInBrowser() async => browserCalls++;

  int height = 0;
  List<AudioTrack> tracks = const [];
  bool captionsAvailable = false;
  bool captionsOn = false;

  PlayerState _reported(PlayerStatus status, {String? error}) => PlayerState(
    status: status,
    error: error,
    videoHeight: height,
    audioTracks: tracks,
    hasCaptions: captionsAvailable,
    captionsOn: captionsOn,
  );

  void emit(PlayerStatus status, {String? error}) => value = _reported(status, error: error);

  @override
  Future<void> open(Channel channel, Quality quality) async {
    opens.add((channel: channel, quality: quality));
    value = _reported(PlayerStatus.buffering);
  }

  @override
  Future<void> play() async {
    playCalls++;
    value = _reported(PlayerStatus.playing);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    value = _reported(PlayerStatus.paused);
  }

  @override
  Future<void> retry() async {
    retryCalls++;
    value = _reported(PlayerStatus.buffering);
  }

  @override
  Future<void> setQuality(Quality quality) async {
    qualities.add(quality);
    value = _reported(value.status, error: value.error);
  }

  @override
  Future<void> setFill(bool fill) async {
    fills.add(fill);
  }

  @override
  Future<void> selectAudio(int index) async {
    audios.add(index);
    tracks = [for (final t in tracks) AudioTrack(index: t.index, label: t.label, selected: t.index == index)];
    value = _reported(value.status, error: value.error);
  }

  @override
  Future<void> setCaptions(bool on) async {
    captions.add(on);
    captionsOn = on;
    value = _reported(value.status, error: value.error);
  }
}

Channel chan(String id, String name, {int? number, List<Programme> programmes = const []}) => Channel(
  id: id,
  source: Source.samsung,
  name: name,
  url: 'http://example/$id',
  number: number,
  programmes: programmes,
);

Future<void> pumpPlayer(
  WidgetTester tester, {
  required AppState state,
  required FakeTvPlayerController fake,
  required List<Channel> list,
  required Channel start,
  Size? size,
  double textScale = 1,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: appTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey('open-player'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlayerScreen(channel: start, list: list, playerController: fake),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-player')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> finish(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// Row buttons may start off-screen in the sideways-scrolling row (test
/// glyphs are wide), so scroll them into view before tapping.
Future<void> tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(finder);
  await tester.pump();
  await tester.pump();
}

Future<void> pressKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(key);
  await tester.pump();
  await tester.sendKeyUpEvent(key);
  await tester.pump();
}

bool buttonHasFocus(WidgetTester tester, Key key) {
  final focus = tester
      .widget<Focus>(find.descendant(of: find.byKey(key), matching: find.byType(Focus)).first)
      .focusNode;
  return focus?.hasPrimaryFocus ?? false;
}

/// The lines of the channel list have focus nodes of their own.
bool panelHasFocus(String key) =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Pressable>()?.key == ValueKey(key);

bool rootHasFocus(WidgetTester tester) =>
    tester.widget<Focus>(find.byKey(const ValueKey('player-root-focus'))).focusNode!.hasPrimaryFocus;

void main() {
  late Directory dir;
  late List<Channel> channels;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('my_tv_player_test');
    channels = [
      chan('a', 'Alpha', number: 1),
      chan('b', 'Beta', number: 2),
      chan('c', 'Gamma', number: 12),
      chan('d', 'Delta', number: 1234),
    ];
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // Settings saves still in flight may have recreated it; ignore.
    }
  });

  AppState makeState({bool isTv = true, Quality quality = Quality.auto}) => AppState(
    net: Net(Directory('${dir.path}/cache')),
    store: Store(dir),
    isTv: isTv,
    settings: AppSettings(quality: quality, iptvEnabled: false),
  );

  testWidgets('opens the start channel with the saved quality and marks it watched', (tester) async {
    final state = makeState(quality: Quality.medium);
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);

    expect(fake.opens, hasLength(1));
    expect(fake.opens.single.channel.id, 'a');
    expect(fake.opens.single.quality, Quality.medium);
    expect(state.settings.recent.first, 'a');
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    expect(find.textContaining('Alpha'), findsWidgets);
    await finish(tester);
  });

  testWidgets('shows tuning while buffering, then programme, height and clock when playing', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final gamma = chan(
      'c',
      'Gamma',
      number: 12,
      programmes: [
        Programme(
          'Morning Show',
          now - const Duration(minutes: 10).inMilliseconds,
          now + const Duration(minutes: 50).inMilliseconds,
        ),
        Programme(
          'News',
          now + const Duration(minutes: 50).inMilliseconds,
          now + const Duration(minutes: 110).inMilliseconds,
        ),
      ],
    );
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: [gamma], start: gamma);

    expect(find.byType(SignalRings), findsOneWidget);

    fake.height = 1080;
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    expect(find.textContaining('Morning Show'), findsWidgets);
    expect(find.textContaining('Next: News'), findsWidgets);
    expect(find.textContaining('1080p'), findsWidgets);
    expect(find.textContaining('Samsung TV Plus'), findsWidgets);
    expect(find.byType(ProgressLine), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data != null && RegExp(r'^\d{2}:\d{2}$').hasMatch(w.data!)),
      findsWidgets,
    );
    await finish(tester);
  });

  testWidgets('text uses the app style, not the fallback for a page without Material', (tester) async {
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: makeState(), fake: fake, list: channels, start: channels[0]);
    final text = tester.widget<RichText>(
      find.descendant(of: find.byKey(const ValueKey('play-pause-button')), matching: find.byType(RichText)).last,
    );
    expect(text.text.style!.decoration, isNot(TextDecoration.underline));
    await finish(tester);
  });

  testWidgets('controls hide after 5 seconds and focus returns to the root node', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 4300));
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 200)); // fades out
    expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);
    expect(rootHasFocus(tester), isTrue);
    await finish(tester);
  });

  testWidgets('controls stay while paused', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('play-pause-button'));
    await tester.pump();
    expect(fake.pauseCalls, 1);

    await tester.pump(const Duration(seconds: 10));
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('controls stay while a list is open', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('quality-button'));
    await tester.pump();

    await tester.pump(const Duration(seconds: 10));
    expect(find.byKey(const ValueKey('quality-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a protected channel on a computer offers the browser', (tester) async {
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: makeState(), fake: fake, list: channels, start: channels[0]);
    fake.value = const PlayerState(status: PlayerStatus.error, error: 'Protected', protected: true);
    await tester.pump();
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect((fake.browserCalls, fake.retryCalls), (1, 0));
    await finish(tester);
  });

  testWidgets('the page of a protected channel works like the player', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    final ask = fake.onBrowserCommand!;
    Map<Object?, Object?> info(Object? told) => (told! as Map)['info'] as Map;

    expect(info(ask('info', ''))['favourite'], isFalse);
    expect(info(ask('favourite', ''))['favourite'], isTrue);
    expect(state.isFavourite('a'), isTrue);
    expect(info(ask('quality', 'low'))['quality'], 'low');
    expect(info(ask('sleep', '30'))['sleeping'], isTrue);
    expect(info(ask('sleep', '0'))['sleeping'], isFalse);
    final list = ask('channels', '')! as Map;
    expect((list['current'], (list['channels'] as List).length), ('a', channels.length));

    expect(ask('open', 'c'), isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'c');
    expect(ask('open', 'gone'), isNull);
    expect(ask('tune', '9876'), {'notice': 'No channel 9876'});
    expect(ask('previous', ''), isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'b');
    await tester.pump(const Duration(seconds: 5));
    await finish(tester);
  });

  testWidgets('controls stay on error', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    fake.emit(PlayerStatus.error, error: 'Stream unavailable');
    await tester.pump();

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Stream unavailable'), findsOneWidget);
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('zapping debounces the open and wraps around', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[1]);
    expect(fake.opens.single.channel.id, 'b');

    await pressKey(tester, LogicalKeyboardKey.channelUp);
    expect(find.textContaining('Gamma'), findsWidgets);
    expect(state.settings.recent.first, 'b');
    await tester.pump(const Duration(milliseconds: 299));
    expect(fake.opens, hasLength(1));
    await tester.pump(const Duration(milliseconds: 2));
    expect(fake.opens, hasLength(2));
    expect(fake.opens.last.channel.id, 'c');
    expect(state.settings.recent.first, 'c');

    await pressKey(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'd');
    await pressKey(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'a');
    await pressKey(tester, LogicalKeyboardKey.channelDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'd');
    await finish(tester);
  });

  testWidgets('fast zapping does not open intermediate channels', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);

    await pressKey(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 100));
    await pressKey(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 300));

    expect(fake.opens.map((o) => o.channel.id), ['a', 'c']);
    await finish(tester);
  });

  testWidgets("a previous channel's late state is not shown for the new channel", (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    await pressKey(tester, LogicalKeyboardKey.channelUp);
    fake.emit(PlayerStatus.error, error: 'Old channel failed');
    await tester.pump();
    expect(find.text('Old channel failed'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.textContaining('Beta'), findsWidgets);

    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'b');
    fake.emit(PlayerStatus.error, error: 'Beta failed');
    await tester.pump();
    expect(find.text('Beta failed'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('OK shows the controls without also pressing play/pause', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 200)); // fades out
    expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    expect(buttonHasFocus(tester, const ValueKey('play-pause-button')), isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(fake.pauseCalls, 0);
    expect(fake.playCalls, 0);
    await finish(tester);
  });

  testWidgets('arrows move between buttons while channel keys still zap', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    await pressKey(tester, LogicalKeyboardKey.select);
    expect(buttonHasFocus(tester, const ValueKey('play-pause-button')), isTrue);
    expect(fake.playCalls + fake.pauseCalls, 0);

    await pressKey(tester, LogicalKeyboardKey.arrowRight);
    expect(buttonHasFocus(tester, const ValueKey('favourite-button')), isTrue);
    await pressKey(tester, LogicalKeyboardKey.arrowRight);
    expect(buttonHasFocus(tester, const ValueKey('channels-button')), isTrue);
    await pressKey(tester, LogicalKeyboardKey.arrowLeft);
    expect(buttonHasFocus(tester, const ValueKey('favourite-button')), isTrue);

    await pressKey(tester, LogicalKeyboardKey.channelDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'd');
    expect(rootHasFocus(tester), isTrue);
    await finish(tester);
  });

  testWidgets('0 goes back to the channel before, and back again', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    Future<void> zero(String id) async {
      await pressKey(tester, LogicalKeyboardKey.digit0);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 400));
      expect(fake.opens.last.channel.id, id);
    }

    await zero('a'); // nothing before it
    expect(find.text('No earlier channel'), findsOneWidget);
    await pressKey(tester, LogicalKeyboardKey.digit1);
    await pressKey(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(fake.opens.last.channel.id, 'c');
    await zero('a');
    await zero('c');
    await finish(tester);
  });

  testWidgets('the channel list opens beside the video and changes the channel', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[1]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('channels-button'));
    await tester.pumpAndSettle();
    expect(panelHasFocus('panel-b'), isTrue);
    fake.emit(PlayerStatus.buffering); // must not take the focus back
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tester.pump();
    expect(panelHasFocus('panel-b'), isTrue);
    await pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(panelHasFocus('panel-c'), isTrue);
    await pressKey(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('panel-c')), findsNothing);
    expect(fake.opens.last.channel.id, 'c');
    expect(rootHasFocus(tester), isTrue);
    await finish(tester);
  });

  testWidgets('the sleep timer is set in the player and warns before it ends', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    var slept = 0;
    state.onSleep = () => slept++;
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0], size: const Size(960, 540));
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('sleep-button'));
    await tapKey(tester, const ValueKey('sleep-option-30'));
    expect(state.sleepAt.value, isNotNull);
    expect(slept, 0);
    await tester.pump(const Duration(minutes: 31));
    expect(slept, 1);
    expect(state.sleepAt.value, isNull);
    await finish(tester);
  });

  testWidgets('Left and Right change the channel again and again, also while the details show', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    Future<void> zap(LogicalKeyboardKey key, String id) async {
      await pressKey(tester, key);
      await tester.pump(const Duration(milliseconds: 300));
      expect(fake.opens.last.channel.id, id);
      expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    }

    await zap(LogicalKeyboardKey.arrowRight, 'b');
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await zap(LogicalKeyboardKey.arrowRight, 'c');
    await zap(LogicalKeyboardKey.arrowLeft, 'b');
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);
    await zap(LogicalKeyboardKey.arrowLeft, 'a');
    await finish(tester);
  });

  testWidgets('Down opens the buttons and Down again leaves them', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    for (final key in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp]) {
      await pressKey(tester, key);
      expect(buttonHasFocus(tester, const ValueKey('play-pause-button')), isTrue);
      await pressKey(tester, key);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);
      expect(rootHasFocus(tester), isTrue);
    }
    await pressKey(tester, LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'b');
    await finish(tester);
  });

  testWidgets('Back hides the controls on TV, then leaves the player', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);

    await pressKey(tester, LogicalKeyboardKey.escape);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);
    expect(rootHasFocus(tester), isTrue);

    await tester.pump(const Duration(milliseconds: 150));
    await pressKey(tester, LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('Back leaves at once on a phone', (tester) async {
    final state = makeState(isTv: false);
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);

    await pressKey(tester, LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('digits show the number, tune after 1.5 seconds and stop at four', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);

    await pressKey(tester, LogicalKeyboardKey.digit1);
    await pressKey(tester, LogicalKeyboardKey.digit2);
    expect(find.text('Channel 12'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1400));
    expect(fake.opens, hasLength(1));
    await tester.pump(const Duration(milliseconds: 600));
    expect(fake.opens.last.channel.id, 'c');
    expect(find.text('Channel 12'), findsNothing);

    await pressKey(tester, LogicalKeyboardKey.digit1);
    await pressKey(tester, LogicalKeyboardKey.digit2);
    await pressKey(tester, LogicalKeyboardKey.digit3);
    await pressKey(tester, LogicalKeyboardKey.numpad4);
    await pressKey(tester, LogicalKeyboardKey.digit5);
    expect(find.text('Channel 1234'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2000));
    expect(fake.opens.last.channel.id, 'd');
    await finish(tester);
  });

  testWidgets('digits with no matching channel show a short notice', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);

    await pressKey(tester, LogicalKeyboardKey.digit9);
    await pressKey(tester, LogicalKeyboardKey.digit9);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.text('No channel 99'), findsOneWidget);
    expect(fake.opens, hasLength(1));

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('No channel 99'), findsNothing);
    await finish(tester);
  });

  testWidgets('the number dialog keeps the focus while the channel plays on', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('number-button'));
    await tester.pump(const Duration(milliseconds: 400));
    fake.emit(PlayerStatus.buffering);
    await tester.pump();
    fake.emit(PlayerStatus.playing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '1');
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    await tester.enterText(find.byType(TextField), '77');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.settings.numbers, {'a': 77});
    expect(buttonHasFocus(tester, const ValueKey('number-button')), isTrue);
    expect(fake.opens.length, 1);
    await finish(tester);
  });

  testWidgets('digits fall back to AppState channels', (tester) async {
    final state = makeState();
    await tester.runAsync(() async {
      final cacheDir = Directory('${dir.path}/cache');
      await cacheDir.create(recursive: true);
      final payload = jsonEncode({
        'regions': {
          'in': {
            'name': 'United Kingdom',
            'channels': {
              'app77': {'name': 'App Seventy Seven', 'chno': 77, 'url': 'http://example/77'},
              'app78': {'name': 'App Seventy Eight', 'chno': 78, 'url': 'http://example/78'},
            },
          },
        },
      });
      await File('${cacheDir.path}/samsung.json.gz').writeAsString(payload);
      await state.refresh();
    });
    await tester.pump();
    expect(state.channels.map((c) => c.number), containsAll(<int>[77, 78]));

    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    await pressKey(tester, LogicalKeyboardKey.digit7);
    await pressKey(tester, LogicalKeyboardKey.digit7);
    await tester.pump(const Duration(milliseconds: 2000));
    expect(fake.opens.last.channel.id, 'sam:app77');

    await pressKey(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'sam:app78');
    await finish(tester);
  });

  testWidgets('error buttons retry and go to the next channel', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.error, error: 'Stream unavailable');
    await tester.pump();
    expect(find.text('Stream unavailable'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('try-again-button')));
    await tester.pump();
    expect(fake.retryCalls, 1);
    expect(find.text('Stream unavailable'), findsNothing);

    fake.emit(PlayerStatus.error, error: 'Stream unavailable');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('next-channel-button')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'b');
    await finish(tester);
  });

  testWidgets('with an error, OK uses its buttons and Left/Right change channel', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.error, error: 'Stream unavailable');
    await tester.pump();
    expect(buttonHasFocus(tester, const ValueKey('try-again-button')), isTrue);

    await pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(buttonHasFocus(tester, const ValueKey('next-channel-button')), isTrue);
    await pressKey(tester, LogicalKeyboardKey.arrowUp);
    expect(buttonHasFocus(tester, const ValueKey('try-again-button')), isTrue);

    await pressKey(tester, LogicalKeyboardKey.select);
    expect(fake.retryCalls, 1);

    fake.emit(PlayerStatus.error, error: 'Stream unavailable');
    await tester.pump();
    await pressKey(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'd');
    await finish(tester);
  });

  testWidgets('media play/pause keys work when hidden and visible', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));

    await pressKey(tester, LogicalKeyboardKey.mediaPause);
    expect(fake.pauseCalls, 1);
    await tester.pump();
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);

    await pressKey(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(fake.playCalls, 1);
    await pressKey(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(fake.pauseCalls, 2);
    await finish(tester);
  });

  testWidgets('phone: tap toggles, swipe zaps, visible back button leaves', (tester) async {
    final state = makeState(isTv: false);
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-back-button')), findsOneWidget);

    await tester.tap(find.byType(PlayerScreen));
    await tester.pump();
    expect(find.byKey(const ValueKey('play-pause-button')), findsNothing);

    await tester.tap(find.byType(PlayerScreen));
    await tester.pump();
    expect(find.byKey(const ValueKey('play-pause-button')), findsOneWidget);

    await tester.fling(find.byType(PlayerScreen), const Offset(0, -320), 1200);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'b');

    await tester.fling(find.byType(PlayerScreen), const Offset(0, 320), 1200);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.opens.last.channel.id, 'a');

    await tester.tap(find.byKey(const ValueKey('phone-back-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('background pauses; foreground retries only if it was playing', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(fake.pauseCalls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fake.retryCalls, 1);

    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('play-pause-button'));
    await tester.pump();
    expect(fake.pauseCalls, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fake.retryCalls, 1);
    await finish(tester);
  });

  testWidgets('leaving while a channel loads never starts it in the background', (tester) async {
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: makeState(), fake: fake, list: channels, start: channels[0]);
    expect(fake.value.status, PlayerStatus.buffering);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(fake.pauseCalls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fake.retryCalls, 1);

    // Leaving within the short delay after a channel change opens nothing until the app is back.
    final opened = fake.opens.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 50));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 1));
    expect(fake.opens.length, opened);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fake.opens.length, opened + 1);
    expect(fake.opens.last.channel.id, channels[1].id);
    await finish(tester);
  });

  testWidgets('quality list updates controller and settings and returns focus', (tester) async {
    final state = makeState(quality: Quality.auto);
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    await tapKey(tester, const ValueKey('quality-button'));
    await tester.pump();
    expect(find.byKey(const ValueKey('quality-list')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quality-option-high')));
    await tester.pump();
    expect(fake.qualities, [Quality.high]);
    expect(state.settings.quality, Quality.high);
    expect(find.byKey(const ValueKey('quality-list')), findsNothing);
    expect(buttonHasFocus(tester, const ValueKey('quality-button')), isTrue);
    await finish(tester);
  });

  testWidgets('audio button appears only with more than one track and chooses a track', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.tracks = const [AudioTrack(index: 0, label: 'English', selected: true)];
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-button')), findsNothing);

    fake.tracks = const [
      AudioTrack(index: 0, label: 'English', selected: true),
      AudioTrack(index: 1, label: 'Spanish', selected: false),
    ];
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-button')), findsOneWidget);

    await tapKey(tester, const ValueKey('audio-button'));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-list')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('audio-option-0')),
        matching: find.byIcon(CupertinoIcons.checkmark_alt),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('audio-option-1')));
    await tester.pump();
    expect(fake.audios, [1]);
    expect(find.byKey(const ValueKey('audio-list')), findsNothing);
    await finish(tester);
  });

  testWidgets('captions button only when available and toggles captions', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    expect(find.byKey(const ValueKey('captions-button')), findsNothing);

    fake.captionsAvailable = true;
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('captions-button'));
    await tester.pump();
    expect(fake.captions, [true]);
    await finish(tester);
  });

  testWidgets('fit/fill and favourite buttons act', (tester) async {
    final state = makeState();
    final fake = FakeTvPlayerController();
    await pumpPlayer(tester, state: state, fake: fake, list: channels, start: channels[0]);
    fake.emit(PlayerStatus.playing);
    await tester.pump();

    await tapKey(tester, const ValueKey('fit-fill-button'));
    await tester.pump();
    expect(fake.fills, [true]);
    expect(find.byWidgetPredicate((w) => w is PillButton && w.label == 'Fill'), findsOneWidget);

    await tapKey(tester, const ValueKey('favourite-button'));
    await tester.pump();
    expect(state.isFavourite('a'), isTrue);
    expect(find.byWidgetPredicate((w) => w is PillButton && w.label == 'Favourited'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('no overflow at 640x360 with text scale 1.5 and long names', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final longName = 'A very long channel name that keeps going and going and going';
    final list = [
      chan(
        'x',
        longName,
        number: 5,
        programmes: [
          Programme(
            'An extremely long programme title that also keeps going here',
            now - const Duration(minutes: 20).inMilliseconds,
            now + const Duration(minutes: 40).inMilliseconds,
          ),
          Programme(
            'Next programme with another quite long title for the row',
            now + const Duration(minutes: 40).inMilliseconds,
            now + const Duration(minutes: 100).inMilliseconds,
          ),
        ],
      ),
    ];
    final state = makeState();
    final fake = FakeTvPlayerController()
      ..height = 2160
      ..tracks = const [
        AudioTrack(index: 0, label: 'English descriptive audio commentary', selected: true),
        AudioTrack(index: 1, label: 'Spanish', selected: false),
      ]
      ..captionsAvailable = true;
    await pumpPlayer(
      tester,
      state: state,
      fake: fake,
      list: list,
      start: list[0],
      size: const Size(640, 360),
      textScale: 1.5,
    );
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    await tapKey(tester, const ValueKey('audio-button'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('no overflow at 360x640 portrait with text scale 1.5 and long names', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final longName = 'A very long channel name that keeps going and going and going';
    final list = [
      chan(
        'x',
        longName,
        number: 5,
        programmes: [
          Programme(
            'An extremely long programme title that also keeps going here',
            now - const Duration(minutes: 20).inMilliseconds,
            now + const Duration(minutes: 40).inMilliseconds,
          ),
          Programme(
            'Next programme with another quite long title for the row',
            now + const Duration(minutes: 40).inMilliseconds,
            now + const Duration(minutes: 100).inMilliseconds,
          ),
        ],
      ),
    ];
    final state = makeState(isTv: false);
    final fake = FakeTvPlayerController()
      ..height = 1080
      ..tracks = const [
        AudioTrack(index: 0, label: 'English', selected: true),
        AudioTrack(index: 1, label: 'Spanish', selected: false),
      ]
      ..captionsAvailable = true;
    await pumpPlayer(
      tester,
      state: state,
      fake: fake,
      list: list,
      start: list[0],
      size: const Size(360, 640),
      textScale: 1.5,
    );
    fake.emit(PlayerStatus.playing);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await finish(tester);
  });
}
