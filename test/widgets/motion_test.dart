import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/screens/player_screen.dart';
import 'package:my_tv/screens/shell.dart';
import 'package:my_tv/services/tv_player.dart';
import 'package:my_tv/theme/theme.dart';
import 'package:my_tv/widgets/channel_card.dart';
import 'package:my_tv/widgets/logo.dart';
import 'package:my_tv/widgets/motion.dart';
import 'package:my_tv/widgets/pressable.dart';
import 'package:my_tv/widgets/show_picture.dart';

import '../screens/player_screen_test.dart' show FakeTvPlayerController;
import '../screens/shell_test.dart' show FakeAppState;

/// The other tests run without animations; these run with them.
void main() {
  late Directory dir;
  setUp(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    dir = Directory.systemTemp.createTempSync('motion');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final channels = [
    for (var i = 0; i < 12; i++)
      Channel(id: 'sam:$i', source: Source.samsung, name: 'Channel $i', url: 'http://x/$i', number: i + 1),
  ];

  Future<FakeAppState> pump(
    WidgetTester tester,
    Widget home, {
    bool isTv = false,
    Size size = const Size(400, 800),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = FakeAppState(dir: dir, isTv: isTv, channels: channels);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: appTheme(), home: home),
      ),
    );
    return state;
  }

  testWidgets('the intro plays once, a tap shortens it and then the app is reachable', (tester) async {
    var taps = 0;
    final app = MaterialApp(
      home: LogoIntro(
        child: TextButton(onPressed: () => taps++, child: const SizedBox.expand()),
      ),
    );
    final intro = find.descendant(of: find.byType(LogoIntro), matching: find.byType(Opacity));
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 300));
    expect(intro, findsOneWidget);
    await tester.tapAt(const Offset(100, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect((intro.evaluate().length, taps), (0, 0));
    await tester.tapAt(const Offset(100, 100));
    expect(taps, 1);
  });

  test('a logo keeps its own background; others stand on glass, or on paper when they are dark', () {
    // Two by two pixels.
    List<int> logo(List<int> ink, {bool solid = false}) => [
      ...ink, ...ink, ...ink, //
      ...solid ? ink : [0, 0, 0, 0],
    ];
    expect(groundOf(logo([200, 20, 30, 255], solid: true), 2), (color: const Color(0xFFC8141E), own: true));
    final onGlass = groundOf(logo([255, 255, 255, 255]), 2);
    expect(groundOf(logo([200, 20, 30, 255]), 2), onGlass);
    final onPaper = groundOf(logo([10, 10, 30, 255]), 2);
    expect((onGlass.own, onPaper.own), (false, false));
    expect(onPaper.color.computeLuminance(), greaterThan(0.8));
    expect(onGlass.color.a, lessThan(0.2), reason: 'clear glass');
    expect(groundOf(List.filled(16, 0), 2), onGlass, reason: 'an empty picture');
  });

  testWidgets('a hidden Reveal keeps its widget until it has faded, and takes no taps', (tester) async {
    var visible = true, taps = 0;
    late StateSetter set;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, s) {
            set = s;
            return Reveal(
              visible: visible,
              builder: (_) => TextButton(onPressed: () => taps++, child: const Text('X')),
            );
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    set(() => visible = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(tester.getCenter(find.text('X')));
    expect(taps, 0);
    // Shown again halfway: still the same widget, no second copy.
    set(() => visible = true);
    await tester.pump();
    expect(find.text('X'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    set(() => visible = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('X'), findsNothing);
  });

  testWidgets('the player grows out of the tapped card and shrinks back', (tester) async {
    final fake = FakeTvPlayerController();
    late Rect card;
    await pump(
      tester,
      Builder(
        builder: (context) => Align(
          alignment: Alignment.bottomRight,
          child: Builder(
            builder: (tile) => GestureDetector(
              onTap: () {
                card = (tile.findRenderObject()! as RenderBox).localToGlobal(Offset.zero) & const Size(120, 80);
                Navigator.of(tile).push(
                  GrowRoute<void>(
                    from: card,
                    builder: (_) => PlayerScreen(channel: channels[0], list: channels, playerController: fake),
                  ),
                );
              },
              child: const SizedBox(width: 120, height: 80, child: Text('card')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final clip = find.ancestor(of: find.byType(PlayerScreen), matching: find.byType(ClipRRect)).first;
    RRect at() => tester.widget<ClipRRect>(clip).clipper!.getClip(const Size(400, 800));
    expect(at().width, inExclusiveRange(119, 400));
    expect(fake.opens.length, 1, reason: 'tuning starts at once, not after the animation');
    await tester.pump(const Duration(milliseconds: 400));
    expect(at().width, 400);
    fake.emit(PlayerStatus.playing);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byKey(const ValueKey('phone-back-button')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PlayerScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: pages, favourites and scrolling with everything moving', (tester) async {
    final state = await pump(tester, const Shell());
    for (final label in ['Browse', 'Search', 'Favourites', 'Settings', 'Home', 'Browse']) {
      await tester.tap(find.descendant(of: find.byType(PhoneNav), matching: find.text(label)));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(tester.takeException(), isNull, reason: label);
    }
    final card = find.byType(ChannelRow).first;
    await tester.longPress(card);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Add to favourites'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.settings.favourites, ['sam:0']);
    await tester.fling(find.byType(GridView), const Offset(0, -500), 1500);
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: a quick walk with the remote keeps up with the animations', (tester) async {
    await pump(tester, const Shell(), isTv: true, size: const Size(960, 540));
    await tester.pump(const Duration(milliseconds: 50));
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(milliseconds: 600));
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(focused.findAncestorWidgetOfExactType<Pressable>(), isNotNull);
    expect(tester.takeException(), isNull);
  });
}
