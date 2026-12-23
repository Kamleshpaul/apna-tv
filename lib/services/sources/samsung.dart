import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/models.dart';
import '../net.dart';
import 'fields.dart';

const _list = 'SamsungTVPlus/.channels.json.gz';

/// Samsung TV Plus channels for [appCountry], from the list published at i.mjh.nz.
Future<Catalog> fetchSamsung(Net net, {bool force = false}) async {
  final path = await net.cached(
    'samsung.json.gz',
    ['https://i.mjh.nz/$_list', 'https://raw.githubusercontent.com/matthuisman/i.mjh.nz/master/$_list'],
    const Duration(hours: 1),
    force: force,
  );
  return Catalog(channels: await Isolate.run(() => _read(path)), regions: const [homeRegion]);
}

List<Channel> _read(String path) {
  var bytes = File(path).readAsBytesSync() as List<int>;
  // The server sometimes unpacks the file on the way.
  if (bytes.length > 1 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = gzip.decode(bytes);
  final json = jsonDecode(utf8.decode(bytes, allowMalformed: true));
  if (json is! Map) throw const FormatException('Not a channel list');
  return samsungChannels(json);
}

/// The channels in [json], by channel number.
List<Channel> samsungChannels(Map<dynamic, dynamic> json) {
  final link = json.text('slug').isEmpty ? 'stvp-{id}' : json.text('slug');
  final headers = {
    'User-Agent': 'okhttp/4.12.0',
    for (final e in json.object('headers').entries)
      if (e.value is String) e.key.toString().toLowerCase() == 'user-agent' ? 'User-Agent' : '${e.key}': '${e.value}',
  };
  final listed = json.object('regions').object(appCountry.toLowerCase()).object('channels');
  return [
    for (final MapEntry(key: id, value: item) in listed.entries)
      if (item is Map)
        Channel(
          id: 'sam:$id',
          source: Source.samsung,
          name: item.text('name').isEmpty ? '$id' : item.text('name'),
          url: item.text('url').isEmpty ? 'https://jmp2.uk/${link.replaceAll('{id}', '$id')}' : item.text('url'),
          description: item.text('description'),
          logo: item.text('logo'),
          group: item.text('group').isEmpty ? 'General' : item.text('group'),
          region: appCountry,
          number: item.number('chno'),
          isHd: RegExp(r'\bHD\b', caseSensitive: false).hasMatch(item.text('name')),
          licenseUrl: item.text('license_url').isEmpty ? null : item.text('license_url'),
          headers: headers,
          programmes: _schedule(item['programs']),
        ),
  ]..sort(byNumberThenName);
}

/// The list gives `[start in seconds, title]` pairs; each show lasts until the next one.
List<Programme> _schedule(Object? raw) {
  final starts = <(int, String)>[
    if (raw is List)
      for (final p in raw)
        if (p is List && p.length > 1 && p[0] is num) ((p[0] as num).toInt() * 1000, '${p[1]}'),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [
    for (final (i, (start, title)) in starts.indexed)
      Programme(title, start, i + 1 < starts.length ? starts[i + 1].$1 : start + Duration.millisecondsPerHour),
  ];
}
