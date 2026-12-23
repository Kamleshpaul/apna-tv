import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Hands a backup from one device to another on the same Wi-Fi. The sender shows a code; the other
/// one looks for a device in the house that knows it.
class BackupSender {
  BackupSender._(this._server, this.code, this._text) {
    _server.listen(_answer, onError: (_) {});
  }

  static const port = 45871;
  static const _path = '/apna-tv-backup';

  final HttpServer _server;
  final String code;
  final String _text;
  int _wrong = 0;
  final _sent = Completer<void>();

  /// Completes when another device has got the backup.
  Future<void> get sent => _sent.future;

  static Future<BackupSender> start(Map<String, dynamic> backup, {int port = port}) async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    final code = (1000 + Random.secure().nextInt(9000)).toString();
    return BackupSender._(server, code, jsonEncode(backup));
  }

  Future<void> _answer(HttpRequest request) async {
    final reply = request.response;
    try {
      if (request.uri.path != _path) {
        reply.statusCode = HttpStatus.notFound;
      } else if (request.headers.value('x-code') != code || _wrong >= 5) {
        _wrong++; // nobody gets to try them all
        reply.statusCode = HttpStatus.forbidden;
      } else {
        reply.headers.contentType = ContentType.json;
        reply.write(_text);
        await reply.close();
        if (!_sent.isCompleted) _sent.complete();
        return;
      }
      await reply.close();
    } catch (_) {
      // The other device went away.
    }
  }

  Future<void> stop() => _server.close(force: true);
}

/// Looks through the home network for the device that shows [code] and gets its backup; null when
/// there is none. [hosts] are for tests.
Future<Map<String, dynamic>?> receiveBackup(String code, {List<String>? hosts, int port = BackupSender.port}) async {
  final all = hosts ?? await _neighbours();
  final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 900);
  Map<String, dynamic>? found;
  var next = 0;
  Future<void> worker() async {
    while (found == null && next < all.length) {
      final host = all[next++];
      try {
        final request = await client.getUrl(Uri(scheme: 'http', host: host, port: port, path: BackupSender._path));
        request.headers.set('x-code', code);
        final reply = await request.close().timeout(const Duration(seconds: 5));
        final text = await utf8.decodeStream(reply).timeout(const Duration(seconds: 5));
        if (reply.statusCode != HttpStatus.ok) continue;
        if (jsonDecode(text) case final Map<String, dynamic> backup) found ??= backup;
      } catch (_) {
        // Nobody there, or somebody else.
      }
    }
  }

  try {
    await Future.wait([for (var i = 0; i < 48; i++) worker()]);
  } finally {
    client.close(force: true);
  }
  return found;
}

/// Every address of the networks this device is in.
Future<List<String>> _neighbours() async {
  final own = [
    for (final face in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final address in face.addresses)
        if (_isPrivate(address.rawAddress)) address.address,
  ];
  return {
    for (final address in own)
      for (var i = 1; i < 255; i++) '${address.substring(0, address.lastIndexOf('.'))}.$i',
  }.difference(own.toSet()).toList();
}

bool _isPrivate(List<int> a) => a[0] == 10 || (a[0] == 192 && a[1] == 168) || (a[0] == 172 && a[1] >= 16 && a[1] < 32);
