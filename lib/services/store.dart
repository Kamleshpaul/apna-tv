import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/models.dart';

/// Settings as one JSON file. Saves are queued and atomic, so a crash never leaves half a file.
class Store {
  Store(this.dir);
  final Directory dir;
  Future<void> _queue = Future.value();

  File get _file => File(p.join(dir.path, 'settings.json'));

  Future<AppSettings> load() async {
    if (!await _file.exists()) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(await _file.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      // Keep the unreadable file and start from defaults.
      await _file.rename(p.join(dir.path, 'settings.corrupt.json'));
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings s) {
    final text = jsonEncode(s.toJson());
    return _queue = _queue.catchError((_) {}).then((_) async {
      await dir.create(recursive: true);
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(_file.path);
    });
  }
}
