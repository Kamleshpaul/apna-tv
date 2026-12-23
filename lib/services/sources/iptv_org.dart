import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/models.dart';
import '../net.dart';
import 'fields.dart';

/// Free channels of [appCountry] from the public iptv-org database.
Future<Catalog> fetchIptvOrg(Net net, {required bool hideAdult, bool force = false}) async {
  Future<String> file(String name) => net.cached(
    'iptv-org-$name.json',
    ['https://iptv-org.github.io/api/$name.json'],
    const Duration(days: 1),
    force: force,
  );
  final warnings = <String>[];
  // Channels are still worth showing without these.
  Future<String?> extra(String name) async {
    try {
      return await file(name);
    } catch (e) {
      warnings.add('Free IPTV $name: ${Net.describe(e)}');
      return null;
    }
  }

  final (channels, streams, logos, categories) = await (
    file('channels'),
    file('streams'),
    extra('logos'),
    extra('categories'),
  ).wait;
  final found = await _join(channels, streams, logos, categories, hideAdult);
  return Catalog(channels: found, regions: const [homeRegion], warnings: warnings);
}

// On its own, so that only the file names are sent to the other isolate.
Future<List<Channel>> _join(String channels, String streams, String? logos, String? categories, bool hideAdult) =>
    Isolate.run(() {
      // The files list the whole world, 18 MB of it. Reading that at every start is too much for a
      // television, so what was found is kept until one of them is newer.
      final kept = File('$channels.$appCountry${hideAdult ? '' : '-all'}.1');
      final from = [channels, streams, ?logos, ?categories];
      try {
        final at = kept.lastModifiedSync();
        if (from.every((path) => !File(path).lastModifiedSync().isAfter(at))) {
          return [for (final row in jsonDecode(kept.readAsStringSync()) as List) _unpack(row as List)];
        }
      } catch (_) {
        // Not there yet, or broken: read them all.
      }
      final found = iptvOrgChannels(
        channels: _rows(channels),
        streams: _rows(streams),
        logos: _rows(logos),
        categories: _rows(categories),
        hideAdult: hideAdult,
      );
      if (logos != null && categories != null) {
        try {
          File('${kept.path}.tmp')
            ..writeAsStringSync(jsonEncode([for (final c in found) _pack(c)]))
            ..renameSync(kept.path);
        } catch (_) {
          // Only slower next time.
        }
      }
      return found;
    });

List<Object?> _pack(Channel c) => [c.id, c.name, c.url, c.description, c.logo, c.group, c.isHd, c.headers];

Channel _unpack(List<dynamic> r) => Channel(
  id: r[0] as String,
  source: Source.iptvOrg,
  name: r[1] as String,
  url: r[2] as String,
  description: r[3] as String,
  logo: r[4] as String,
  group: r[5] as String,
  region: appCountry,
  isHd: r[6] as bool,
  headers: (r[7] as Map).cast<String, String>(),
);

Iterable<Map<dynamic, dynamic>> _rows(String? path) {
  if (path == null) return const [];
  final json = jsonDecode(File(path).readAsStringSync());
  if (json is! List) throw const FormatException('Not a list');
  return json.whereType<Map<dynamic, dynamic>>();
}

/// Joins the database's tables into channels that have something to play.
List<Channel> iptvOrgChannels({
  required Iterable<Map<dynamic, dynamic>> channels,
  required Iterable<Map<dynamic, dynamic>> streams,
  Iterable<Map<dynamic, dynamic>> logos = const [],
  Iterable<Map<dynamic, dynamic>> categories = const [],
  required bool hideAdult,
}) {
  final wanted = {
    for (final c in channels)
      if (c.text('id').isNotEmpty &&
          c.text('country').toUpperCase() == appCountry &&
          c.text('closed').isEmpty &&
          !(hideAdult && c.flag('is_nsfw')))
        c.text('id'): c,
  };
  final stream = _best(streams, wanted, _streamScore);
  final logo = _best(logos, wanted, (l) => (l['in_use'] == false ? 0 : 2) + (l['feed'] == null ? 1 : 0));
  final categoryNames = {for (final c in categories) c.text('id'): c.text('name')};

  return [
    for (final MapEntry(key: id, value: c) in wanted.entries)
      if (stream[id] case final s?)
        Channel(
          id: 'iptv:$id',
          source: Source.iptvOrg,
          name: c.text('name').isEmpty ? id : c.text('name'),
          url: s.text('url'),
          description: [c.text('network'), ...s.texts('labels')].where((t) => t.isNotEmpty).join(' · '),
          logo: logo[id]?.text('url') ?? '',
          group: switch (c.texts('categories')) {
            [final first, ...] => categoryNames[first] ?? '${first[0].toUpperCase()}${first.substring(1)}',
            _ => 'General',
          },
          region: appCountry,
          isHd: _lines(s) >= 720,
          headers: {
            if (s.text('referrer').isNotEmpty) 'Referer': s.text('referrer'),
            if (s.text('user_agent').isNotEmpty) 'User-Agent': s.text('user_agent'),
          },
        ),
  ]..sort(byNumberThenName);
}

/// The highest scoring row with an address for each wanted channel; the first one wins a tie.
Map<String, Map<dynamic, dynamic>> _best(
  Iterable<Map<dynamic, dynamic>> rows,
  Map<String, Object?> wanted,
  int Function(Map<dynamic, dynamic>) score,
) {
  final best = <String, Map<dynamic, dynamic>>{};
  for (final row in rows) {
    final id = row.text('channel');
    if (!wanted.containsKey(id) || row.text('url').isEmpty) continue;
    final current = best[id];
    if (current == null || score(row) > score(current)) best[id] = row;
  }
  return best;
}

/// Adaptive streams play most reliably, blocked ones least; after that the sharpest.
int _streamScore(Map<dynamic, dynamic> s) {
  final hls = Uri.tryParse(s.text('url'))?.path.endsWith('.m3u8') ?? false;
  final blocked = s.texts('labels').any((l) => l.toLowerCase() == 'geo-blocked');
  return (hls ? 200000 : 0) + (blocked ? 0 : 100000) + _lines(s);
}

int _lines(Map<dynamic, dynamic> s) => int.tryParse(RegExp(r'^\d+').stringMatch(s.text('quality')) ?? '') ?? 0;
