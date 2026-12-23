import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_tv/services/jio/jio_account.dart';
import 'package:my_tv/services/jio/jio_client.dart';

class MemoryVault extends JioVault {
  MemoryVault([this.saved]);
  String? saved;
  @override
  Future<String?> read() async => saved;
  @override
  Future<void> write(String value) async => saved = value;
}

/// Answers JioTV's addresses from [routes] (matched by the end of the path) and records requests.
class FakeJio {
  final seen = <http.Request>[];
  final routes = <String, http.Response Function(http.Request)>{};

  http.Client get http_ => MockClient((r) async {
    seen.add(r);
    for (final MapEntry(key: path, value: answer) in routes.entries) {
      if (r.url.path.endsWith(path)) return answer(r);
    }
    return http.Response('', 404);
  });

  void json(String path, Object body, {int status = 200}) => routes[path] = (_) => http.Response(jsonEncode(body), status);
  Iterable<http.Request> to(String path) => seen.where((r) => r.url.path.endsWith(path));
}

final now = DateTime.utc(2026, 12, 23, 10);
int get nowSeconds => now.millisecondsSinceEpoch ~/ 1000;

JioAccount account({int? accessAt, int? ssoAt}) => JioAccount(
  device: 'd' * 16,
  access: 'AT',
  refresh: 'RT',
  sso: 'SSO',
  unique: 'U',
  subscriber: 'S',
  user: 'ID',
  accessAt: accessAt ?? nowSeconds,
  ssoAt: ssoAt ?? nowSeconds,
);

JioClient client(FakeJio fake, MemoryVault vault) => JioClient(client: fake.http_, vault: vault, clock: () => now);
