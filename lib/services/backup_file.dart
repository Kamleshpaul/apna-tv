import 'dart:convert';

import 'package:flutter/services.dart';

/// Keeps a backup in a file that the user picks with the phone's own file chooser.
abstract final class BackupFile {
  static const _channel = MethodChannel('my_tv/files');

  /// Returns false when the user changed their mind.
  static Future<bool> save(Map<String, dynamic> backup) async {
    final day = DateTime.now().toIso8601String().substring(0, 10);
    return await _channel.invokeMethod<bool>('save', {'name': 'ApnaTV-$day.json', 'text': jsonEncode(backup)}) ?? false;
  }

  /// Null when the user changed their mind. Throws a [FormatException] for any other file.
  static Future<Map<String, dynamic>?> open() async {
    final text = await _channel.invokeMethod<String>('open');
    if (text == null) return null;
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic> || json['favourites'] is! List) throw const FormatException('Not a backup');
    return json;
  }
}
