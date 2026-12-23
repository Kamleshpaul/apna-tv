import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/models.dart';
import '../services/jio/jio_client.dart';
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
  List<Channel> _all = const [];
  Map<String, Channel> _byId = const {};

  /// Every loaded channel: playlists, then JioTV, Samsung and iptv-org.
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
  Future<void> refresh({bool force = false}) =>
      Future.wait([for (final s in Source.values) _load(s, force: force)]);

  Future<void> _load(Source source, {bool force = false}) async {
    final generation = _generation[source] = (_generation[source] ?? 0) + 1;
    _loading.add(source);
    notifyListeners();
    Catalog result;
    try {
      result = switch (source) {
        Source.jio => await _fetchJio(),
        Source.samsung => _settings.samsungEnabled
            ? await fetchSamsung(net, force: force)
            : const Catalog(),
        Source.iptvOrg => _settings.iptvEnabled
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
    _all = _numbered([
      ...catalog(Source.playlist).channels,
      for (final c in catalog(Source.jio).channels)
        if (_jioGuide[c.id] case final guide?) c.copyWith(programmes: guide) else c,
      ...catalog(Source.samsung).channels,
      ...catalog(Source.iptvOrg).channels,
    ]);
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
    _update(_settings.copyWith(
      favourites: adding ? [..._settings.favourites, c.id] : _settings.favourites.where((id) => id != c.id).toList(),
    ));
    return adding;
  }

  void markWatched(Channel c) => _update(_settings.copyWith(
    recent: [c.id, ..._settings.recent.where((id) => id != c.id)].take(AppSettings.maxRecent).toList(),
  ));

  /// Gives [c] a number of the user's own, taking it from any other channel; null brings back the
  /// one it came with.
  void setNumber(Channel c, int? number) {
    _update(_settings.copyWith(numbers: {
      for (final MapEntry(:key, :value) in _settings.numbers.entries)
        if (key != c.id && value != number) key: value,
      c.id: ?number,
    }));
    _rebuild();
  }

  void clearNumbers() {
    _update(_settings.copyWith(numbers: const {}));
    _rebuild();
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
