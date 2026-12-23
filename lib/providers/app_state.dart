import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/models.dart';
import '../services/jio/jio_client.dart';
import '../services/channel_check.dart';
import '../services/net.dart';
import '../services/sources/iptv_org.dart';
import '../services/sources/m3u.dart';
import '../services/sources/samsung.dart';
import '../services/store.dart';
import '../services/updater.dart';

/// Channels, settings and the actions that change them.
class AppState extends ChangeNotifier {
  AppState({required this.net, required this.store, required this.isTv, this.jio, this.updater, AppSettings? settings})
    : _settings = settings ?? const AppSettings() {
    jio?.onSessionEnded = (reason) {
      _jioNotice = reason;
      unawaited(_load(Source.jio));
    };
    _planReminder();
  }

  final Net net;
  final Store store;

  /// Null where JioTV isn't available.
  final JioClient? jio;

  /// Null where the app can't update itself.
  final Updater? updater;
  bool _jioSignedIn = false;
  bool get jioSignedIn => _jioSignedIn;
  String? _jioNotice;
  final _jioGuide = <String, List<Programme>>{};

  /// Television or box with a remote, as opposed to a phone.
  final bool isTv;

  AppSettings _settings;
  AppSettings get settings => _settings;

  final _catalogs = <Source, Catalog>{};
  final _loading = <Source>{};
  final _generation = <Source, int>{};
  List<Channel> _everything = const [];
  List<Channel> _all = const [];
  Map<String, Channel> _byId = const {};

  /// Every loaded channel that is to be shown: playlists, then JioTV, Samsung and iptv-org.
  List<Channel> get channels => _all;
  bool get loading => _loading.isNotEmpty;
  bool isLoading(Source s) => _loading.contains(s);
  Catalog catalog(Source s) => _catalogs[s] ?? const Catalog();
  List<String> get warnings => [for (final s in Source.values) ...catalog(s).warnings];
  Channel? byId(String id) => _byId[id];
  List<Channel> _resolve(List<String> ids) => [for (final id in ids) ?_byId[id]];
  List<Channel> get favourites => _resolve(_settings.favourites);
  List<Channel> get recent => _resolve(_settings.recent);
  bool isFavourite(String id) => _settings.favourites.contains(id);

  /// A readable name for a region code; playlist names come back unchanged.
  String regionName(String code) {
    for (final c in _catalogs.values) {
      for (final r in c.regions) {
        if (r.code == code) return r.name;
      }
    }
    return code;
  }

  /// Loads every source. [force] skips the disk cache.
  Future<void> refresh({bool force = false}) => Future.wait([for (final s in Source.values) _load(s, force: force)]);

  Future<void> _load(Source source, {bool force = false}) async {
    final generation = _generation[source] = (_generation[source] ?? 0) + 1;
    _loading.add(source);
    notifyListeners();
    Catalog result;
    try {
      result = switch (source) {
        Source.jio => await _fetchJio(),
        Source.samsung => _settings.samsungEnabled ? await fetchSamsung(net, force: force) : const Catalog(),
        Source.iptvOrg =>
          _settings.iptvEnabled
              ? await fetchIptvOrg(net, hideAdult: _settings.hideAdult, force: force)
              : const Catalog(),
        Source.playlist => await fetchPlaylists(net, _settings.playlists, force: force),
      };
    } catch (e) {
      // Keep what was already loaded and say what failed.
      final old = catalog(source);
      result = Catalog(
        channels: old.channels,
        regions: old.regions,
        warnings: ['${source.label}: ${e is JioError ? e.message : Net.describe(e)}'],
      );
    }
    if (_generation[source] != generation) return; // a newer load replaced this one
    _catalogs[source] = result;
    _loading.remove(source);
    _rebuild();
    if (source == Source.jio) unawaited(_prefetchJioGuide());
  }

  void _rebuild() {
    _everything = _numbered([
      ...catalog(Source.playlist).channels,
      for (final c in catalog(Source.jio).channels)
        if (_jioGuide[c.id] case final guide?) c.copyWith(programmes: guide) else c,
      ...catalog(Source.samsung).channels,
      ...catalog(Source.iptvOrg).channels,
    ]);
    _filter();
  }

  void _filter() {
    _all = visibleChannels(_everything, _settings);
    _byId = {for (final c in _all) c.id: c};
    notifyListeners();
  }

  /// [channels] with the user's own numbers. A number the user gave away no longer belongs to the
  /// channel that came with it.
  List<Channel> _numbered(List<Channel> channels) {
    final own = _settings.numbers;
    if (own.isEmpty) return channels;
    final taken = {for (final c in channels) ?own[c.id]};
    return [
      for (final c in channels)
        if (own[c.id] case final number?)
          c.withNumber(number)
        else if (taken.contains(c.number))
          c.withNumber(null)
        else
          c,
    ];
  }

  Future<Catalog> _fetchJio() async {
    final jio = this.jio;
    _jioSignedIn = jio != null && await jio.signedIn();
    if (jio == null || !_jioSignedIn) return Catalog(warnings: [?_jioNotice]);
    final channels = await jio.channels();
    // JioTV may have ended the session while answering; its public list isn't playable then.
    _jioSignedIn = await jio.signedIn();
    return _jioSignedIn ? Catalog(channels: channels) : Catalog(warnings: [?_jioNotice]);
  }

  /// JioTV's guide comes one channel at a time, so only the channels shown first get theirs up
  /// front; the rest when they are watched.
  Future<void> _prefetchJioGuide() {
    final first = <String, Channel>{
      for (final c in [...recent, ...favourites, ...catalog(Source.jio).channels])
        if (c.source == Source.jio) c.id: c,
    };
    return _loadJioGuide(first.values.take(36));
  }

  Future<void> _loadJioGuide(Iterable<Channel> channels) async {
    final jio = this.jio;
    if (jio == null || channels.isEmpty) return;
    try {
      final guide = await jio.guide(channels);
      if (guide.isEmpty) return;
      _jioGuide.addAll(guide);
      _rebuild();
    } on JioError catch (e) {
      debugPrint('JioTV guide: $e'); // channels work without it
    }
  }

  /// [c] with an address the player can open. JioTV gives out a new one for every viewing.
  Future<Channel> resolveStream(Channel c) async => c.source == Source.jio && jio != null ? await jio!.open(c) : c;

  /// Fetches what's on [c] when that isn't known yet.
  Future<void> ensureGuide(Channel c) async {
    if (c.source != Source.jio) return;
    if ((byId(c.id) ?? c).nowAt(DateTime.now().millisecondsSinceEpoch) != null) return;
    await _loadJioGuide([c]);
  }

  /// Call after signing in through [jio].
  Future<void> jioSignInFinished() {
    _jioNotice = null;
    _jioSignedIn = true;
    return _load(Source.jio);
  }

  Future<void> jioSignOut() async {
    _jioNotice = null;
    try {
      await jio?.signOut();
    } finally {
      await _load(Source.jio);
    }
  }

  void _update(AppSettings next) {
    _settings = next;
    notifyListeners();
    unawaited(store.save(next).catchError((Object e) => debugPrint('Settings not saved: $e')));
  }

  /// Returns true when the channel is now a favourite.
  bool toggleFavourite(Channel c) {
    final adding = !isFavourite(c.id);
    _update(
      _settings.copyWith(
        favourites: adding ? [..._settings.favourites, c.id] : _settings.favourites.where((id) => id != c.id).toList(),
      ),
    );
    return adding;
  }

  void markWatched(Channel c) => _update(
    _settings.copyWith(
      recent: [c.id, ..._settings.recent.where((id) => id != c.id)].take(AppSettings.maxRecent).toList(),
    ),
  );

  /// Gives [c] a number of the user's own, taking it from any other channel; null brings back the
  /// one it came with.
  void setNumber(Channel c, int? number) {
    _update(
      _settings.copyWith(
        numbers: {
          for (final MapEntry(:key, :value) in _settings.numbers.entries)
            if (key != c.id && value != number) key: value,
          c.id: ?number,
        },
      ),
    );
    _rebuild();
  }

  void clearNumbers() {
    _update(_settings.copyWith(numbers: const {}));
    _rebuild();
  }

  // ------------------------------------------------------------------ hidden and dead channels

  /// What the user hid, and what is left out because it never plays.
  List<Channel> get hiddenChannels => [
    for (final c in _everything)
      if (_settings.hidden.contains(c.id)) c,
  ];
  List<Channel> get brokenChannels => [
    for (final c in _everything)
      if (_settings.isBroken(c.id) && !_settings.hidden.contains(c.id)) c,
  ];

  void hide(Channel c) {
    _update(_settings.copyWith(hidden: [..._settings.hidden.where((id) => id != c.id), c.id]));
    _filter();
  }

  /// Shows [ids] again, whether they were hidden or didn't play.
  void showAgain(Iterable<String> ids) {
    final back = ids.toSet();
    _update(
      _settings.copyWith(
        hidden: [
          for (final id in _settings.hidden)
            if (!back.contains(id)) id,
        ],
        failures: {
          for (final MapEntry(:key, :value) in _settings.failures.entries)
            if (!back.contains(key)) key: value,
        },
      ),
    );
    _filter();
  }

  void setHideBroken(bool on) {
    _update(_settings.copyWith(hideBroken: on));
    _filter();
  }

  static const _near = Duration(minutes: 10);
  DateTime? _playedAt;

  /// Failures that may be the internet's fault: they count once something else plays.
  final _doubtful = <String, DateTime>{};

  /// [c] did not play. JioTV's channels are left alone: there it is mostly the sign-in.
  void channelFailed(Channel c) {
    if (c.source == Source.jio) return;
    final now = DateTime.now();
    if (_playedAt case final at? when now.difference(at) < _near) {
      _countFailures([c.id], now);
    } else {
      _doubtful[c.id] = now;
    }
  }

  void channelPlayed(Channel c) {
    final now = _playedAt = DateTime.now();
    _doubtful.remove(c.id);
    if (_settings.failures.containsKey(c.id)) showAgain([c.id]);
    final failed = [
      for (final MapEntry(:key, :value) in _doubtful.entries)
        if (now.difference(value) < _near) key,
    ];
    _doubtful.clear();
    if (failed.isNotEmpty) _countFailures(failed, now);
  }

  /// Trying again and again within minutes is one failure.
  void _countFailures(List<String> ids, DateTime now) {
    final ms = now.millisecondsSinceEpoch;
    final next = {..._settings.failures};
    for (final id in ids) {
      final old = next[id];
      if (old != null && ms - old.lastMs < _near.inMilliseconds) continue;
      next[id] = (count: (old?.count ?? 0) + 1, lastMs: ms);
    }
    _update(_settings.copyWith(failures: next));
    _filter();
  }

  /// How far the check of all channels is (0–1); null while there is none.
  final checking = ValueNotifier<double?>(null);

  /// Asks every free and playlist channel's server whether it is there. Returns how many are not, or
  /// null when none answered, which means that there is no internet.
  Future<int?> checkChannels() async {
    if (checking.value != null) return null;
    checking.value = 0;
    try {
      final all = [
        for (final c in _everything)
          if ((c.source == Source.iptvOrg || c.source == Source.playlist) && !_settings.hidden.contains(c.id)) c,
      ];
      final found = await checkAll(all, (p) => checking.value = p);
      if (!found.values.contains(Answer.plays)) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final next = {..._settings.failures};
      var dead = 0;
      for (final MapEntry(:key, :value) in found.entries) {
        switch (value) {
          case Answer.plays:
            next.remove(key);
          case Answer.slow:
            next[key] = (count: next[key]?.count ?? 1, lastMs: now);
          case Answer.dead:
            dead++;
            next[key] = (count: AppSettings.maxFailures, lastMs: now);
        }
      }
      _update(_settings.copyWith(failures: next));
      _filter();
      return dead;
    } finally {
      checking.value = null;
    }
  }

  // ------------------------------------------------------------------ kids mode and backup

  void setKids(bool on, {String? pin}) {
    _update(_settings.copyWith(kids: on, pin: pin));
    _filter();
  }

  Future<void> restore(Map<String, dynamic> backup) {
    _update(_settings.restored(backup));
    _planReminder();
    _filter();
    return refresh();
  }

  // ------------------------------------------------------------------ guide and reminders

  /// Channels that have a schedule or can get one.
  List<Channel> get guideChannels => [
    for (final c in channels)
      if (c.programmes.isNotEmpty || c.source == Source.jio) c,
  ];

  final _guideAsked = <String, DateTime>{};

  /// Gets the schedules of those [channels] that don't have one or whose is running out. Those that
  /// didn't get one are asked for again after five minutes.
  Future<void> loadGuide(Iterable<Channel> channels) {
    final now = DateTime.now(), soon = now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
    bool needs(Channel c) {
      if (c.source != Source.jio || (c.programmes.isNotEmpty && c.programmes.last.endMs >= soon)) return false;
      final asked = _guideAsked[c.id];
      return asked == null || now.difference(asked) >= const Duration(minutes: 5);
    }

    final needed = channels.where(needs).toList();
    for (final c in needed) {
      _guideAsked[c.id] = now;
    }
    return _loadJioGuide(needed);
  }

  /// The show that starts now and that the user wanted to be told about.
  final due = ValueNotifier<Reminder?>(null);
  Timer? _reminderTimer;

  bool isReminded(Channel c, Programme p) =>
      _settings.reminders.any((r) => r.channelId == c.id && r.startMs == p.startMs);

  /// Returns true when there is a reminder now.
  bool toggleReminder(Channel c, Programme p) {
    final had = isReminded(c, p);
    _update(
      _settings.copyWith(
        reminders: [
          for (final r in _settings.reminders)
            if (r.channelId != c.id || r.startMs != p.startMs) r,
          if (!had) Reminder(channelId: c.id, title: p.title, startMs: p.startMs),
        ],
      ),
    );
    _planReminder();
    return !had;
  }

  /// Sets the clock for the next reminder. Timers stand still while the app is away, so this is
  /// also called on coming back; what began more than ten minutes ago is forgotten.
  void checkReminders() => _planReminder();

  void _planReminder() {
    _reminderTimer?.cancel();
    if (_settings.reminders.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final waiting = [
      for (final r in _settings.reminders)
        if (r.startMs > now) r,
    ];
    final started = [
      for (final r in _settings.reminders)
        if (r.startMs <= now && now - r.startMs < _near.inMilliseconds) r,
    ];
    if (waiting.length < _settings.reminders.length) {
      _settings = _settings.copyWith(reminders: waiting);
      unawaited(store.save(_settings).catchError((Object e) => debugPrint('Settings not saved: $e')));
    }
    if (started.isNotEmpty) due.value = started.last;
    if (waiting.isEmpty) return;
    final next = waiting.map((r) => r.startMs).reduce((a, b) => a < b ? a : b);
    _reminderTimer = Timer(Duration(milliseconds: next - now + 50), _planReminder);
  }

  // ------------------------------------------------------------------ sleep timer

  /// When the app closes by itself; null when it doesn't.
  final sleepAt = ValueNotifier<DateTime?>(null);

  /// Called when that time has come.
  VoidCallback? onSleep;
  Timer? _sleepTimer;

  void sleepIn(Duration? time) {
    _sleepTimer?.cancel();
    sleepAt.value = time == null ? null : DateTime.now().add(time);
    if (time == null) return;
    _sleepTimer = Timer(time, () {
      final late = DateTime.now().difference(sleepAt.value!);
      sleepAt.value = null;
      // The clock stood still while the app was away: don't close it on somebody who comes back.
      if (late < const Duration(minutes: 1)) onSleep?.call();
    });
  }

  @override
  void dispose() {
    _reminderTimer?.cancel();
    _sleepTimer?.cancel();
    super.dispose();
  }

  void clearRecent() => _update(_settings.copyWith(recent: const []));
  void clearFavourites() => _update(_settings.copyWith(favourites: const []));
  void setQuality(Quality q) => _update(_settings.copyWith(quality: q));
  void setResumeLast(bool on) => _update(_settings.copyWith(resumeLast: on));

  Future<void> setSamsungEnabled(bool on) {
    _update(_settings.copyWith(samsungEnabled: on));
    return _load(Source.samsung);
  }

  Future<void> setIptvEnabled(bool on) {
    _update(_settings.copyWith(iptvEnabled: on));
    return _load(Source.iptvOrg);
  }

  Future<void> setHideAdult(bool on) {
    _update(_settings.copyWith(hideAdult: on));
    return _load(Source.iptvOrg);
  }

  Future<void> addPlaylist(Playlist p) {
    _update(_settings.copyWith(playlists: [..._settings.playlists.where((x) => x.url != p.url), p]));
    return _load(Source.playlist);
  }

  Future<void> removePlaylist(Playlist p) {
    _update(_settings.copyWith(playlists: _settings.playlists.where((x) => x.url != p.url).toList()));
    return _load(Source.playlist);
  }
}

/// Gives widgets the [AppState]; `AppScope.of(context)` rebuilds them when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Without rebuilding on changes, for callbacks and initState.
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
