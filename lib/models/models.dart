/// The only country whose channels are shown. The user's own playlists are not filtered.
const appCountry = 'IN';

/// Where a channel comes from.
enum Source {
  jio('JioTV'),
  samsung('Samsung TV Plus'),
  iptvOrg('Free IPTV'),
  playlist('My playlists');

  const Source(this.label);
  final String label;
}

enum Quality {
  auto('Auto'),
  high('High'),
  medium('Medium'),
  low('Low');

  const Quality(this.label);
  final String label;
}

/// One show in a channel's schedule.
class Programme {
  const Programme(this.title, this.startMs, this.endMs, {this.photo = '', this.poster = ''});
  final String title;
  final int startMs;
  final int endMs;

  /// Address of a wide (16:9) picture of the show, or empty.
  final String photo;

  /// Address of an upright (3:4) one.
  final String poster;

  bool isLiveAt(int nowMs) => nowMs >= startMs && nowMs < endMs;

  double progressAt(int nowMs) =>
      endMs <= startMs ? 0 : ((nowMs - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
}

class Channel {
  const Channel({
    required this.id,
    required this.source,
    required this.name,
    required this.url,
    this.description = '',
    this.logo = '',
    this.group = 'General',
    this.region = '',
    this.number,
    this.isHd = false,
    this.licenseUrl,
    this.headers = const {},
    this.programmes = const [],
  });

  /// Stable and unique across sources: `jio:…`, `sam:…`, `iptv:…` or `m3u:…`.
  final String id;
  final Source source;
  final String name;
  final String url;
  final String description;
  final String logo;
  final String group;

  /// Upper-case country code; the language for JioTV and the playlist's name for playlists.
  final String region;
  final int? number;
  final bool isHd;

  /// Widevine licence address for protected channels.
  final String? licenseUrl;

  /// Extra request headers the stream needs (User-Agent, Referer).
  final Map<String, String> headers;

  /// Sorted by start time; empty when there is no schedule.
  final List<Programme> programmes;

  /// The same channel with [number], which may be null.
  Channel withNumber(int? number) => _copy(number, url, licenseUrl, programmes);

  Channel copyWith({String? url, String? licenseUrl, List<Programme>? programmes}) =>
      _copy(number, url ?? this.url, licenseUrl ?? this.licenseUrl, programmes ?? this.programmes);

  Channel _copy(int? number, String url, String? licenseUrl, List<Programme> programmes) => Channel(
    id: id,
    source: source,
    name: name,
    url: url,
    description: description,
    logo: logo,
    group: group,
    region: region,
    number: number,
    isHd: isHd,
    licenseUrl: licenseUrl,
    headers: headers,
    programmes: programmes,
  );

  Programme? nowAt(int nowMs) {
    for (final p in programmes) {
      if (p.isLiveAt(nowMs)) return p;
    }
    return null;
  }

  Programme? nextAt(int nowMs) {
    for (final p in programmes) {
      if (p.startMs > nowMs) return p;
    }
    return null;
  }
}

/// A country or region: upper-case [code] and readable [name].
class Region {
  const Region(this.code, this.name);
  final String code;
  final String name;
}

/// The region of every channel that isn't from a playlist or JioTV.
const homeRegion = Region(appCountry, 'India');

/// Numbered channels first, in order; then by name.
int byNumberThenName(Channel a, Channel b) {
  final byNumber = (a.number ?? 1 << 30).compareTo(b.number ?? 1 << 30);
  return byNumber != 0 ? byNumber : a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// What a source returns. [warnings] are readable lines about parts that failed.
class Catalog {
  const Catalog({this.channels = const [], this.regions = const [], this.warnings = const []});
  final List<Channel> channels;
  final List<Region> regions;
  final List<String> warnings;
}

/// An M3U playlist the user added.
class Playlist {
  const Playlist({required this.name, required this.url});
  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};
  static Playlist fromJson(Map<String, dynamic> j) =>
      Playlist(name: '${j['name'] ?? ''}', url: '${j['url'] ?? ''}');
}

class AppSettings {
  const AppSettings({
    this.favourites = const [],
    this.recent = const [],
    this.numbers = const {},
    this.quality = Quality.auto,
    this.resumeLast = false,
    this.samsungEnabled = true,
    this.iptvEnabled = true,
    this.hideAdult = true,
    this.playlists = const [],
  });

  final List<String> favourites;

  /// Most recent first.
  final List<String> recent;

  /// The channel numbers the user chose, by channel id.
  final Map<String, int> numbers;
  final Quality quality;
  final bool resumeLast;
  final bool samsungEnabled;
  final bool iptvEnabled;
  final bool hideAdult;
  final List<Playlist> playlists;

  static const maxRecent = 24;

  AppSettings copyWith({
    List<String>? favourites,
    List<String>? recent,
    Map<String, int>? numbers,
    Quality? quality,
    bool? resumeLast,
    bool? samsungEnabled,
    bool? iptvEnabled,
    bool? hideAdult,
    List<Playlist>? playlists,
  }) => AppSettings(
    favourites: favourites ?? this.favourites,
    recent: recent ?? this.recent,
    numbers: numbers ?? this.numbers,
    quality: quality ?? this.quality,
    resumeLast: resumeLast ?? this.resumeLast,
    samsungEnabled: samsungEnabled ?? this.samsungEnabled,
    iptvEnabled: iptvEnabled ?? this.iptvEnabled,
    hideAdult: hideAdult ?? this.hideAdult,
    playlists: playlists ?? this.playlists,
  );

  Map<String, dynamic> toJson() => {
    'favourites': favourites,
    'recent': recent,
    'numbers': numbers,
    'quality': quality.name,
    'resumeLast': resumeLast,
    'samsungEnabled': samsungEnabled,
    'iptvEnabled': iptvEnabled,
    'hideAdult': hideAdult,
    'playlists': [for (final p in playlists) p.toJson()],
  };

  static AppSettings fromJson(Map<String, dynamic> j) {
    List<String> strings(Object? v) => v is List ? v.whereType<String>().toList() : const [];
    return AppSettings(
      favourites: strings(j['favourites']),
      recent: strings(j['recent']),
      numbers: {
        if (j['numbers'] case final Map<String, dynamic> numbers)
          for (final MapEntry(:key, :value) in numbers.entries)
            if (value is int) key: value,
      },
      quality: Quality.values.asNameMap()[j['quality']] ?? Quality.auto,
      resumeLast: j['resumeLast'] == true,
      samsungEnabled: j['samsungEnabled'] != false,
      iptvEnabled: j['iptvEnabled'] != false,
      hideAdult: j['hideAdult'] != false,
      playlists: [
        if (j['playlists'] is List)
          for (final p in j['playlists'] as List)
            if (p is Map<String, dynamic>) Playlist.fromJson(p),
      ],
    );
  }
}
