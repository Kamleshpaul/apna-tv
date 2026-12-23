import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/screens/guide_screen.dart';
import 'package:my_tv/screens/home_screen.dart';
import 'package:my_tv/screens/player_screen.dart';
import 'package:my_tv/screens/shell.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';
import 'package:my_tv/services/updater.dart';
import 'package:my_tv/theme/theme.dart';
import 'package:my_tv/widgets/channel_card.dart';
import 'package:my_tv/widgets/motion.dart';
import 'package:my_tv/widgets/pressable.dart';

class _FakeNet extends Net {
  _FakeNet(super.dir);
  @override
  Future<String> cached(
    String name,
    List<String> urls,
    Duration maxAge, {
    bool force = false,
  }) async => throw const SocketException('fake network');
}

class _FakeUpdater extends Updater {
  _FakeUpdater() : super(isTv: true, dir: Directory.systemTemp);
  String? released;
  @override
  Future<AppUpdate?> check() async => switch (released) {
    null => null,
    final v => AppUpdate(version: v, url: Uri.parse('https://x/tv'), size: 3),
  };
}

class FakeAppState extends AppState {
  FakeAppState({
    required Directory dir,
    required bool isTv,
    AppSettings? settings,
    List<Channel> channels = const [],
    Map<Source, Catalog>? catalogs,
    bool loading = false,
    super.updater,
  }) : _channels = channels,
       _catalogs = catalogs ?? _deriveCatalogs(channels),
       _loading = loading,
       super(
         net: _FakeNet(dir),
         store: Store(dir),
         isTv: isTv,
         settings: settings ?? const AppSettings(),
       );

  final List<Channel> _channels;
  final Map<Source, Catalog> _catalogs;
  bool _loading;
  int refreshCalls = 0;
  bool? lastRefreshForce;

  static Map<Source, Catalog> _deriveCatalogs(List<Channel> channels) {
    const regions = [
      Region('IN', 'India'),
      Region('US', 'United States'),
      Region('GB', 'United Kingdom'),
    ];
    return {
      for (final s in Source.values)
        s: Catalog(
          channels: [
            for (final c in channels)
              if (c.source == s) c,
          ],
          regions: s == Source.playlist ? const [] : regions,
        ),
    };
  }

  void setLoading(bool v) {
    _loading = v;
    notifyListeners();
  }

  @override
  List<Channel> get channels => _channels;
  @override
  bool get loading => _loading;
  @override
  Catalog catalog(Source s) => _catalogs[s] ?? const Catalog();
  @override
  bool isLoading(Source s) => _loading;

  Map<String, Channel> get _byId => {for (final c in _channels) c.id: c};
  @override
  Channel? byId(String id) => _byId[id];
  List<Channel> _resolveFake(List<String> ids) => [
    for (final id in ids)
      if (_byId[id] != null) _byId[id]!,
  ];
  @override
  List<Channel> get favourites => _resolveFake(settings.favourites);
  @override
  List<Channel> get recent => _resolveFake(settings.recent);
  @override
  String regionName(String code) {
    for (final c in _catalogs.values) {
      for (final r in c.regions) {
        if (r.code == code) return r.name;
      }
    }
    return const {
          'IN': 'India',
          'US': 'United States',
          'GB': 'United Kingdom',
        }[code] ??
        code;
  }

  @override
  Future<void> refresh({bool force = false}) async {
    refreshCalls++;
    lastRefreshForce = force;
    notifyListeners();
  }
}

List<Channel> _fixtures() {
  final now = DateTime.now().millisecondsSinceEpoch;
  const halfHour = 1800000;
  Programme prog(String title, int start, int end) =>
      Programme(title, start, end);
  return [
    const Channel(
      id: 'm3u:1',
      source: Source.playlist,
      name: 'Kappa Kids',
      url: 'https://x/1',
      group: 'Kids',
      region: 'My List',
    ),
    Channel(
      id: 'sam:1',
      source: Source.samsung,
      name: 'Alpha News',
      url: 'https://x/2',
      group: 'News',
      region: 'IN',
      number: 1,
      programmes: [
        prog('Morning Bulletin', now - halfHour, now + halfHour),
        prog('Midday Report', now + halfHour, now + 5400000),
      ],
    ),
    Channel(
      id: 'sam:2',
      source: Source.samsung,
      name: 'Beta Sports',
      url: 'https://x/3',
      group: 'Sports',
      region: 'US',
      programmes: [prog('Grand Final', now - halfHour, now + halfHour)],
    ),
    const Channel(
      id: 'sam:3',
      source: Source.samsung,
      name: 'Gamma Music',
      url: 'https://x/4',
      group: 'Music',
      region: 'IN',
    ),
    const Channel(
      id: 'sam:4',
      source: Source.samsung,
      name: 'A very long television channel name for testing purposes',
      url: 'https://x/5',
      group: 'Entertainment',
      region: 'US',
    ),
    Channel(
      id: 'iptv:1',
      source: Source.iptvOrg,
      name: 'Delta News',
      url: 'https://x/6',
      group: 'News',
      region: 'IN',
      programmes: [
        prog('News Tonight', now - halfHour, now + halfHour),
        prog('Late Film', now + halfHour, now + 5400000),
      ],
    ),
    const Channel(
      id: 'iptv:2',
      source: Source.iptvOrg,
      name: 'Newsweek Daily',
      url: 'https://x/7',
      group: 'General',
      region: 'GB',
    ),
    Channel(
      id: 'iptv:3',
      source: Source.iptvOrg,
      name: 'Zeta Movies',
      url: 'https://x/8',
      group: 'Movies',
      region: 'US',
      programmes: [prog('News Special', now - halfHour, now + halfHour)],
    ),
  ];
}

Future<FakeAppState> _pumpShell(
  WidgetTester tester, {
  required bool isTv,
  Size size = const Size(360, 640),
  double textScale = 1.0,
  AppSettings? settings,
  List<Channel>? channels,
  Map<Source, Catalog>? catalogs,
  bool loading = false,
  Updater? updater,
}) async {
  final dir = Directory.systemTemp.createTempSync('mytv_shell_test_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = FakeAppState(
    dir: dir,
    isTv: isTv,
    settings:
        settings ??
        const AppSettings(recent: ['sam:1'], favourites: ['iptv:1']),
    channels: channels ?? _fixtures(),
    catalogs: catalogs,
    loading: loading,
    updater: updater,
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: appTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Shell(),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 350));
  return state;
}

void _focusText(WidgetTester tester, String text) {
  Focus.of(tester.element(find.text(text).first)).requestFocus();
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyDownEvent(k);
  await tester.sendKeyUpEvent(k);
  await tester.pump(const Duration(milliseconds: 80));
}

String? _focusedLabel() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  String? found;
  ctx.visitAncestorElements((e) {
    final w = e.widget;
    if (w is PillButton) {
      found = w.label;
      return false;
    }
    if (w is Pressable && w.label != null) {
      found = w.label;
      return false;
    }
    return true;
  });
  return found;
}

bool _focusInside(Type type) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  var inside = false;
  ctx.visitAncestorElements((e) {
    if (e.widget.runtimeType == type) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

Future<void> _dragSettingsUp(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, -500));
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _ensureTextVisible(WidgetTester tester, String text) async {
  final f = find.text(text, skipOffstage: false);
  if (f.evaluate().isNotEmpty) {
    await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
    return;
  }
  await _dragSettingsUp(tester);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final f = find.text(text, skipOffstage: false);
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 250));
  await tester.tap(f.first);
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets(
    'TV: Watch focused at start, Up reaches the menu, Down returns, OK opens a page',
    (tester) async {
      await _pumpShell(tester, isTv: true, size: const Size(960, 540));
      expect(find.byType(PhoneNav), findsNothing);
      expect(_focusedLabel(), 'Watch');

      // Up from the topmost button goes to the menu, landing on the current page (Home).
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focusedLabel(), 'Home');
      await _key(tester, LogicalKeyboardKey.arrowLeft); // the end of the menu
      expect(_focusedLabel(), 'Home');

      // Right to Browse, OK opens it; focus stays in the menu.
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focusedLabel(), 'Browse');
      await _key(tester, LogicalKeyboardKey.enter);
      expect(find.text('All (8)'), findsOneWidget);
      expect(_focusedLabel(), 'Browse');

      // Down into the page and further, then Up all the way back to the menu.
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusedLabel(), 'All (8)');
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusedLabel(), isNot(anyOf('All (8)', 'Browse')));
      for (var i = 0; i < 3 && _focusedLabel() != 'Browse'; i++) {
        await _key(tester, LogicalKeyboardKey.arrowUp);
      }
      expect(_focusedLabel(), 'Browse');

      // Back from a page goes Home and focus is restored into Home.
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusInside(HomeScreen), isFalse);
      await _systemBack(tester);
      expect(_focusedLabel(), 'Watch');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('TV: opening Search does not autofocus the text field', (
    tester,
  ) async {
    await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    await _key(tester, LogicalKeyboardKey.arrowUp);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focusedLabel(), 'Search');
    await _key(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TextField), findsOneWidget);
    // Focus is still on the menu entry, not in the field (no keyboard).
    expect(_focusedLabel(), 'Search');
    // Down reaches the field when the user chooses to type.
    await _key(tester, LogicalKeyboardKey.arrowDown);
    final ctx = FocusManager.instance.primaryFocus?.context;
    expect(ctx, isNotNull);
    var inField = ctx!.widget is EditableText;
    ctx.visitAncestorElements((e) {
      if (e.widget is EditableText) inField = true;
      return !inField;
    });
    expect(inField, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV favourites: removing a favourite keeps focus in the grid', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      isTv: true,
      size: const Size(960, 540),
      settings: const AppSettings(favourites: ['sam:1', 'sam:2']),
    );
    await _key(tester, LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 3; i++) {
      await _key(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(_focusedLabel(), 'Favourites');
    await _key(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Alpha News'), findsWidgets);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusInside(ChannelCard), isTrue);
    await tester.longPress(
      find.widgetWithText(ChannelCard, 'Alpha News').first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from favourites'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Alpha News'), findsNothing);
    expect(find.text('Beta Sports'), findsWidgets);
    // Focus was restored to a remaining card rather than vanishing.
    expect(FocusManager.instance.primaryFocus, isNotNull);
    expect(_focusInside(ChannelCard), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: the bar switches pages in portrait and landscape', (
    tester,
  ) async {
    await _pumpShell(tester, isTv: false);
    expect(find.byType(PhoneNav), findsOneWidget);
    expect(
      tester.widget<PhoneNav>(find.byType(PhoneNav)).selectedIndex,
      0,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Browse'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester.widget<PhoneNav>(find.byType(PhoneNav)).selectedIndex,
      1,
    );
    expect(find.text('All (8)'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Search'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Favourites'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Delta News'), findsOneWidget);

    // Landscape.
    tester.view.physicalSize = const Size(640, 360);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Settings'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester.widget<PhoneNav>(find.byType(PhoneNav)).selectedIndex,
      4,
    );
    expect(find.text('Default quality'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone browse filtering: source, Samsung home region, category, resets',
    (tester) async {
      await _pumpShell(tester, isTv: false);
      await tester.tap(
        find.descendant(
          of: find.byType(PhoneNav),
          matching: find.text('Browse'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Kappa Kids'), findsWidgets);
      expect(find.byType(ChannelRow), findsWidgets);

      // Samsung: region defaults to the home country (IN) when it exists.
      await tester.tap(find.text('Samsung TV Plus (4)'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Region: India'), findsOneWidget);
      expect(find.text('Alpha News'), findsWidgets);
      expect(find.text('Gamma Music'), findsWidgets);
      expect(find.text('Beta Sports'), findsNothing);
      expect(find.text('Delta News'), findsNothing);

      // Category within Samsung + India.
      await _tapText(tester, 'News (1)');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Alpha News'), findsWidgets);
      expect(find.text('Gamma Music'), findsNothing);

      // Region via bottom sheet back to all regions; News still applies.
      await tester.tap(find.text('Region: India'));
      await tester.pumpAndSettle();
      expect(find.text('All regions'), findsWidgets);
      await tester.tap(find.text('All regions').first);
      await tester.pumpAndSettle();
      expect(find.text('Region: All regions'), findsOneWidget);

      // Pick US region, then Sports category.
      await tester.tap(find.text('Region: All regions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('United States').first);
      await tester.pumpAndSettle();
      expect(find.text('Region: United States'), findsOneWidget);
      expect(find.text('Sports (1)', skipOffstage: false), findsOneWidget);
      await _tapText(tester, 'Sports (1)');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Beta Sports'), findsWidgets);

      // Switching back to Samsung re-defaults region to home and drops Sports.
      await tester.tap(find.text('All (8)'));
      await tester.pump(const Duration(milliseconds: 300));
      // All + US + Sports still shows Beta only.
      expect(find.text('Beta Sports'), findsWidgets);
      expect(find.text('Alpha News'), findsNothing);
      await tester.tap(find.text('Samsung TV Plus (4)'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Region: India'), findsOneWidget);
      expect(find.text('Alpha News'), findsWidgets);
      expect(find.text('Beta Sports'), findsNothing);
    },
  );

  testWidgets('browse only offers sources that have channels', (tester) async {
    final channels = _fixtures()
        .where((c) => c.source == Source.samsung)
        .toList();
    await _pumpShell(tester, isTv: false, channels: channels);
    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Browse'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('All (4)'), findsOneWidget);
    expect(find.text('Samsung TV Plus (4)'), findsOneWidget);
    expect(find.text('Free IPTV (3)'), findsNothing);
    expect(find.text('My playlists (1)'), findsNothing);
  });

  testWidgets(
    'search: 2 letters, prefix first, programme matches, debounce, Down leaves field',
    (tester) async {
      await _pumpShell(tester, isTv: false);
      await tester.tap(
        find.descendant(
          of: find.byType(PhoneNav),
          matching: find.text('Search'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      final field = find.byType(TextField);

      await tester.enterText(field, 'n');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Type at least 2 letters'), findsOneWidget);

      await tester.enterText(field, 'news');
      await tester.pump(const Duration(milliseconds: 100));
      // Debounce: not applied yet.
      expect(find.textContaining('Type at least 2 letters'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('4 results'), findsOneWidget);
      expect(find.text('Newsweek Daily'), findsOneWidget);
      expect(find.text('Alpha News'), findsWidgets);
      expect(find.text('Delta News'), findsWidgets);
      expect(find.text('Zeta Movies'), findsOneWidget);
      // Prefix match ("Newsweek Daily") is the first card.
      final firstCard = tester
          .widgetList<ChannelRow>(find.byType(ChannelRow))
          .first;
      expect(firstCard.channel.name, 'Newsweek Daily');

      // Down from the field moves focus into the results grid.
      await tester.tap(field);
      await tester.pump(const Duration(milliseconds: 150));
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusInside(ChannelRow), isTrue);

      // A channel number is enough by itself.
      await tester.enterText(field, '1');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 result'), findsOneWidget);
      expect(tester.widget<ChannelRow>(find.byType(ChannelRow).first).channel.name, 'Alpha News');

      await tester.enterText(field, 'zzzz');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('No matches for "zzzz".'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home: featured, continue watching, source rows, See all opens Browse on that source',
    (tester) async {
      await _pumpShell(tester, isTv: false);
      expect(find.textContaining('Alpha News'), findsWidgets);
      expect(find.text('Morning Bulletin'), findsWidgets);
      expect(find.textContaining('min left'), findsWidgets);
      expect(find.textContaining('Next: Midday Report'), findsOneWidget);
      expect(
        find.text('Continue watching', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('Samsung TV Plus', skipOffstage: false), findsWidgets);
      expect(find.text('Free IPTV', skipOffstage: false), findsWidgets);
      expect(find.byWidgetPredicate((w) => w is PillButton && w.label == 'Add to favourites'), findsOneWidget);

      await _tapText(tester, 'See all');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Region: India'), findsOneWidget);
      expect(find.text('Samsung TV Plus (4)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('TV: See all puts the remote on the source it opens, also the second time', (tester) async {
    await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    for (final source in [Source.iptvOrg, Source.samsung]) {
      tester.widget<HomeScreen>(find.byType(HomeScreen, skipOffstage: false)).onSeeAll(source);
      await tester.pumpAndSettle();
      expect(_focusedLabel(), startsWith(source.label));
    }
  });

  testWidgets('home: without recents featured falls back to first channel', (
    tester,
  ) async {
    await _pumpShell(tester, isTv: false, settings: const AppSettings());
    expect(find.text('Continue watching'), findsNothing);
    expect(find.text('Kappa Kids'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home: loading, empty and failed states with Retry', (
    tester,
  ) async {
    final loadingState = await _pumpShell(
      tester,
      isTv: false,
      channels: const [],
      loading: true,
    );
    expect(find.text('Loading channels...'), findsOneWidget);
    loadingState.setLoading(false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No channels yet'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(loadingState.refreshCalls, 1);
    expect(loadingState.lastRefreshForce, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home: failed state shows warnings', (tester) async {
    await _pumpShell(
      tester,
      isTv: false,
      channels: const [],
      catalogs: const {
        Source.samsung: Catalog(
          warnings: ['Samsung TV Plus: could not connect'],
        ),
      },
    );
    expect(find.text('Channels could not be loaded'), findsOneWidget);
    expect(find.text('Samsung TV Plus: could not connect'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favourites: phone empty note tells how to add', (tester) async {
    await _pumpShell(tester, isTv: false, settings: const AppSettings());
    await tester.tap(
      find.descendant(
        of: find.byType(PhoneNav),
        matching: find.text('Favourites'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.text('Long-press a channel to add it to favourites.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings: quality, toggles, playlist add validation and remove confirm, reload, clears',
    (tester) async {
      final state = await _pumpShell(
        tester,
        isTv: false,
        settings: const AppSettings(
          recent: ['sam:1'],
          favourites: ['iptv:1'],
          playlists: [
            Playlist(name: 'Seed', url: 'https://seed.example/x.m3u'),
          ],
        ),
        catalogs: const {
          Source.samsung: Catalog(
            warnings: ['Samsung TV Plus: could not connect'],
          ),
        },
      );
      await tester.tap(
        find.descendant(
          of: find.byType(PhoneNav),
          matching: find.text('Settings'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // Quality.
      await tester.tap(find.text('High'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(state.settings.quality, Quality.high);

      // Toggles.
      await tester.tap(find.text('Resume last channel'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(state.settings.resumeLast, isTrue);
      // Samsung toggle by tap; later rows by focusing them and pressing OK
      // (pointer taps on rows in this scrolling list race the focus scroll).
      await tester.tap(find.text('Samsung TV Plus').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.settings.samsungEnabled, isFalse);
      _focusText(tester, 'Free IPTV');
      await tester.pump(const Duration(milliseconds: 300));
      await _key(tester, LogicalKeyboardKey.enter);
      expect(state.settings.iptvEnabled, isFalse);

      // Hide adult toggle is just below the sources.
      _focusText(tester, 'Hide adult channels');
      await tester.pump(const Duration(milliseconds: 300));
      await _key(tester, LogicalKeyboardKey.enter);
      expect(state.settings.hideAdult, isFalse);

      // Add playlist validation.
      await _ensureTextVisible(tester, 'Add playlist');
      await tester.tap(find.text('Add playlist'));
      await tester.pump(const Duration(milliseconds: 400));
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), 'Mine');
      await tester.enterText(fields.at(1), 'notaurl');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Add playlist'),
            )
            .last,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Enter a valid http or https address.'), findsOneWidget);
      await tester.enterText(fields.at(1), 'https://example.com/list.m3u');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Add playlist'),
            )
            .last,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        state.settings.playlists.map((p) => p.name),
        containsAll(['Seed', 'Mine']),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // Reload channels (force) with counts and a warning present.
      await _ensureTextVisible(tester, 'Reload channels');
      expect(
        find.text('Samsung TV Plus: could not connect', skipOffstage: false),
        findsWidgets,
      );
      await tester.tap(find.text('Reload channels'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.lastRefreshForce, isTrue);
      expect(state.refreshCalls, greaterThanOrEqualTo(1));

      // Remove playlist: cancel keeps it, confirm removes it.
      await _ensureTextVisible(tester, 'Seed');
      await tester.tap(find.text('Remove').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Remove playlist?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(state.settings.playlists.length, 2);
      await _ensureTextVisible(tester, 'Seed');
      await tester.tap(find.text('Remove').first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Remove'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(state.settings.playlists.map((p) => p.name), ['Mine']);

      // Clear recent with confirmation.
      await _ensureTextVisible(tester, 'Clear recent channels');
      await tester.tap(find.text('Clear recent channels'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Clear'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(state.settings.recent, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('resume last channel opens the player once at start', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      isTv: false,
      settings: const AppSettings(resumeLast: true, recent: ['sam:2']),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PlayerScreen), findsOneWidget);
    await _systemBack(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets(
    'no overflow at 360x640 phone with text scale 1.5 on every page',
    (tester) async {
      await _pumpShell(tester, isTv: false, textScale: 1.5);
      expect(tester.takeException(), isNull);
      for (final label in ['Browse', 'Search', 'Favourites', 'Settings']) {
        await tester.tap(
          find.descendant(
            of: find.byType(PhoneNav),
            matching: find.text(label),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: 'page $label');
        if (label == 'Search') {
          await tester.enterText(find.byType(TextField), 'news');
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
        }
        if (label == 'Settings') {
          for (var i = 0; i < 6; i++) {
            await _dragSettingsUp(tester);
            expect(
              tester.takeException(),
              isNull,
              reason: 'settings scroll $i',
            );
          }
        }
      }
    },
  );

  testWidgets('no overflow at 960x540 TV with text scale 1.5', (tester) async {
    await _pumpShell(
      tester,
      isTv: true,
      size: const Size(960, 540),
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);

    Future<void> tapRail(String label) async {
      await tester.tap(find.byWidgetPredicate((w) => w is Pressable && w.label == label));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: label);
    }

    await tapRail('Browse');
    await tapRail('Search');
    await tester.enterText(find.byType(TextField), 'news');
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull, reason: 'search results');
    await tapRail('Favourites');
    await tapRail('Settings');
    for (var i = 0; i < 6; i++) {
      await _dragSettingsUp(tester);
      expect(tester.takeException(), isNull, reason: 'tv settings scroll $i');
    }
    await tapRail('Home');
  });

  for (final scale in [1.0, 1.5]) {
    testWidgets('a phone on its side has room for channels, text scale $scale', (tester) async {
      await _pumpShell(tester, isTv: false, size: const Size(850, 392), textScale: scale);
      expect(tester.takeException(), isNull);

      Future<void> open(String label) async {
        await tester.tap(find.descendant(of: find.byType(PhoneNav), matching: find.text(label)));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: label);
      }

      await open('Browse');
      final nav = tester.getRect(find.byType(PhoneNav));
      final label = tester.getRect(find.descendant(of: find.byType(PhoneNav), matching: find.text('Browse')));
      final icon = tester.getRect(find.descendant(of: find.byType(PhoneNav), matching: find.byType(Icon)).at(1));
      expect(label.center.dy, closeTo(icon.center.dy, 2));
      expect(nav.contains(label.bottomRight), isTrue);

      final title = find.byType(PageTitle);
      expect(title.hitTestable(), findsOneWidget);
      await tester.dragFrom(const Offset(420, 280), const Offset(0, -260));
      await tester.pump(const Duration(milliseconds: 400));
      expect(title.hitTestable(), findsNothing);
      expect(find.byType(ChannelRow).hitTestable(), findsWidgets);

      await open('Search');
      final hint = find.textContaining('Type at least');
      // With large text it may start behind the menu, and scrolls into view.
      if (scale > 1) {
        await tester.dragFrom(const Offset(420, 250), const Offset(0, -150));
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(tester.getRect(hint).bottom, lessThanOrEqualTo(nav.top));
      if (scale > 1) {
        await tester.dragFrom(const Offset(420, 200), const Offset(0, 200));
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.enterText(find.byType(TextField), 'news');
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull, reason: 'search results');
      await open('Favourites');
      await open('Settings');
      await open('Home');
    });
  }

  testWidgets('holding a channel lets the user give it a number', (tester) async {
    final state = await _pumpShell(tester, isTv: false, size: const Size(360, 640), textScale: 1.5);
    await tester.tap(find.descendant(of: find.byType(PhoneNav), matching: find.text('Favourites')));
    await tester.pumpAndSettle();
    Future<void> openDialog() async {
      await tester.longPress(find.textContaining('Delta News').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('channel number'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await openDialog();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('from 1 to 9999'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1');
    await tester.pumpAndSettle();
    expect(find.text('Alpha News has this number now and will lose it.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '12345');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.settings.numbers, {'iptv:1': 1234});
    expect(find.textContaining('1234'), findsWidgets, reason: 'the card shows it');

    await openDialog();
    await tester.ensureVisible(find.text('Use original'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use original'));
    await tester.pumpAndSettle();
    expect(state.settings.numbers, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final (scale, oneLine) in [(1.0, true), (2.0, false)]) {
    testWidgets('dialog buttons are equally wide and apart, text scale $scale', (tester) async {
      await _pumpShell(tester, isTv: false, size: const Size(392, 850), textScale: scale);
      await tester.tap(find.descendant(of: find.byType(PhoneNav), matching: find.text('Favourites')));
      await tester.pumpAndSettle();
      await tester.longPress(find.textContaining('Delta News').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('channel number'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final cancel = tester.getRect(find.widgetWithText(PillButton, 'Cancel'));
      final save = tester.getRect(find.widgetWithText(PillButton, 'Save'));
      expect(save.width, closeTo(cancel.width, 0.5));
      if (oneLine) {
        expect(save.top, cancel.top);
        expect(save.left - cancel.right, closeTo(10, 0.5));
      } else {
        expect(cancel.top - save.bottom, closeTo(10, 0.5));
      }
    });
  }

  testWidgets('TV: a number typed on any page opens its channel, but not while typing text', (tester) async {
    await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    final chip = find.byKey(const ValueKey('number-entry'));
    await _key(tester, LogicalKeyboardKey.digit7);
    expect(find.descendant(of: chip, matching: find.text('7')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.text('No channel 7'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2100));
    expect(chip, findsNothing);

    await tester.tap(find.byWidgetPredicate((w) => w is Pressable && w.label == 'Search'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 100));
    await _key(tester, LogicalKeyboardKey.digit1);
    expect(chip, findsNothing);

    await tester.tap(find.byWidgetPredicate((w) => w is Pressable && w.label == 'Settings'));
    await tester.pump(const Duration(milliseconds: 400));
    await _key(tester, LogicalKeyboardKey.digit1);
    expect(find.descendant(of: chip, matching: find.text('Alpha News')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<PlayerScreen>(find.byType(PlayerScreen)).channel.id, 'sam:1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV browse: the grown card at the edge is not cut', (tester) async {
    await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    await tester.tap(find.byWidgetPredicate((w) => w is Pressable && w.label == 'Browse'));
    await tester.pump(const Duration(milliseconds: 400));
    final grid = tester.getRect(find.byType(GridView));
    final cards = tester.widgetList<ChannelCard>(find.byType(ChannelCard)).map((c) => tester.getRect(find.byWidget(c)));
    for (final card in cards) {
      final grown = Rect.fromCenter(center: card.center, width: card.width * 1.06, height: card.height * 1.06);
      expect(grown.left, greaterThanOrEqualTo(grid.left));
      expect(grown.right, lessThanOrEqualTo(grid.right));
    }
    expect(cards, isNotEmpty);
  });

  testWidgets('home shows favourites first; removing the last one keeps the focus', (tester) async {
    final state = await _pumpShell(
      tester,
      isTv: true,
      size: const Size(960, 1200),
      settings: const AppSettings(recent: ['sam:1', 'sam:2'], favourites: ['iptv:1']),
    );
    await tester.pumpAndSettle();
    final home = find.byType(HomeScreen);
    Finder title(String text) => find.descendant(of: home, matching: find.text(text));
    expect(tester.getTopLeft(title('Favourites')).dy, lessThan(tester.getTopLeft(title('Continue watching')).dy));

    final card = find.descendant(of: home, matching: find.widgetWithText(ChannelCard, 'Delta News')).first;
    Focus.of(tester.element(find.descendant(of: card, matching: find.text('Delta News')))).requestFocus();
    await tester.pump();
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from favourites'));
    await tester.pumpAndSettle();
    expect(state.settings.favourites, isEmpty);
    expect(title('Favourites'), findsNothing);
    expect(FocusManager.instance.primaryFocus!.context, isNotNull);
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
  });

  testWidgets('a release made while the app is open is offered, and after Cancel only the next one', (tester) async {
    final updater = _FakeUpdater();
    await _pumpShell(tester, isTv: true, size: const Size(960, 540), updater: updater);
    final popup = find.text('Update available');
    Future<void> wait() async {
      await tester.pump(const Duration(minutes: 15));
      await tester.pumpAndSettle();
    }

    await wait();
    expect(popup, findsNothing);
    updater.released = '0.1.1';
    await wait();
    expect(popup, findsOneWidget);
    expect(find.textContaining('0.1.1'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await wait();
    expect(popup, findsNothing);
    updater.released = '0.1.2';
    await wait();
    expect(find.textContaining('0.1.2'), findsOneWidget);
  });

  testWidgets('the TV guide: the remote moves through time and channels, OK sets a reminder', (tester) async {
    final state = await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    unawaited(openGuide(tester.element(find.byType(HomeScreen))));
    await tester.pumpAndSettle();
    Finder marked(String title) =>
        find.descendant(of: find.byKey(const ValueKey('guide-marked')), matching: find.text(title));
    expect(marked('Morning Bulletin'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(marked('Midday Report'), findsOneWidget);
    expect(state.settings.reminders, isEmpty);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(state.settings.reminders.single.title, 'Midday Report');
    expect(find.byType(GuideScreen), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(state.settings.reminders, isEmpty);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(marked('Grand Final'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(marked('Morning Bulletin'), findsOneWidget);
    await _systemBack(tester);
    await tester.pumpAndSettle();
    expect(find.byType(GuideScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a due reminder asks, and Cancel leaves everything as it is', (tester) async {
    final state = await _pumpShell(tester, isTv: true, size: const Size(960, 540));
    state.due.value = const Reminder(channelId: 'sam:1', title: 'Midday Report', startMs: 0);
    await tester.pumpAndSettle();
    expect(find.text('Starts now on Alpha News.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('kids mode locks Settings until the PIN is entered', (tester) async {
    final state = await _pumpShell(tester, isTv: false, size: const Size(420, 5200));
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on kids mode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, '4821');
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect((state.settings.kids, state.settings.pin), (true, '4821'));
    expect(find.text('Clear favourites'), findsNothing);

    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, '1111');
    await tester.tap(find.text('Turn off').last);
    await tester.pumpAndSettle();
    expect(find.text('That is not the PIN.'), findsOneWidget);
    expect(state.settings.kids, true);
    await tester.enterText(find.byType(EditableText).last, '4821');
    await tester.tap(find.text('Turn off').last);
    await tester.pumpAndSettle();
    expect((state.settings.kids, state.settings.pin), (false, ''));
    expect(find.text('Clear favourites'), findsOneWidget);
  });

  testWidgets('holding a channel can hide it', (tester) async {
    final state = await _pumpShell(tester, isTv: true, size: const Size(960, 1200));
    await tester.pumpAndSettle();
    await tester.longPress(find.widgetWithText(ChannelCard, 'Morning Bulletin').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide this channel'));
    await tester.pumpAndSettle();
    expect(state.settings.hidden, ['sam:1']);
  });
}
