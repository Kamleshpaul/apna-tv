import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_tv/services/pictures.dart';

void main() {
  test('a logo is kept for a week although the server says an hour', () async {
    final service = PictureService(
      client: MockClient((_) async => http.Response('x', 200, headers: {'cache-control': 'max-age=3600'})),
    );
    final reply = await service.get('https://example.com/a.png');
    expect(reply.validTill.difference(DateTime.now()).inDays, greaterThanOrEqualTo(6));
    expect(await reply.content.length, 1);
  });

  test('a server that never answers is given up', () async {
    final service = PictureService(
      client: MockClient((_) => Completer<http.Response>().future),
      patience: const Duration(milliseconds: 20),
    );
    await expectLater(service.get('https://example.com/a.png'), throwsA(isA<TimeoutException>()));
  });
}
