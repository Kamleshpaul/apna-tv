import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_tv/services/updater.dart';
import 'package:my_tv/theme/theme.dart';
import 'package:my_tv/widgets/update_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const app = MethodChannel('my_tv/app');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late List<MethodCall> calls;
  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    calls = [];
    messenger.setMockMethodCallHandler(app, (call) async {
      calls.add(call);
      return call.method == 'version' ? '0.1.9' : null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(app, null);
    dir.deleteSync(recursive: true);
  });

  Updater updater(String tag, {bool isTv = true, int size = 3}) => Updater(
    isTv: isTv,
    dir: dir,
    client: MockClient((r) async {
      if (r.url.host != 'api.github.com') return http.Response('apk', 200);
      return http.Response(
        jsonEncode({
          'tag_name': tag,
          'assets': [
            for (final kind in ['mobile', 'tv'])
              {'name': 'ApnaTV-$kind-1.apk', 'size': size, 'browser_download_url': 'https://x/$kind'},
          ],
        }),
        200,
      );
    }),
  );

  test('versions are compared as numbers', () {
    expect(Updater.isNewer('0.1.10', '0.1.9'), true);
    expect(Updater.isNewer('1.0', '0.9.9'), true);
    expect(Updater.isNewer('0.1.0', '0.1'), false);
    expect(Updater.isNewer('0.1.8', '0.1.9'), false);
  });

  test('finds the file for this kind of device, and nothing when up to date', () async {
    expect((await updater('v0.2.0').check())!.url.path, '/tv');
    expect((await updater('v0.2.0', isTv: false).check())!.url.path, '/mobile');
    expect(await updater('v0.1.9').check(), null);
  });

  test('downloads and hands over the file; a short download is refused', () async {
    final whole = updater('v0.2.0');
    final progress = <double>[];
    await whole.install((await whole.check())!, progress.add);
    expect(progress.last, 1);
    expect(calls.last.method, 'install');
    expect(File(calls.last.arguments as String).readAsStringSync(), 'apk');
    final short = updater('v0.2.0', size: 9);
    await expectLater(short.install((await short.check())!, (_) {}), throwsA(isA<HttpException>()));
  });

  testWidgets('the dialog says what went wrong and can be closed', (tester) async {
    messenger.setMockMethodCallHandler(app, (call) async {
      throw PlatformException(code: 'install', message: 'The update was not installed.');
    });
    final u = updater('v0.2.0');
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showUpdateDialog(
              context,
              u,
              AppUpdate(version: '0.2.0', url: Uri.parse('https://x/tv'), size: 3),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0.2.0'), findsOneWidget);
    await tester.tap(find.text('Update'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    expect(find.text('The update was not installed.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsNothing);
  });
}
