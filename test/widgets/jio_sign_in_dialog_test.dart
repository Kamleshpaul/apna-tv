import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/models/models.dart';
import 'package:my_tv/providers/app_state.dart';
import 'package:my_tv/screens/settings_screen.dart';
import 'package:my_tv/services/jio/jio_client.dart';
import 'package:my_tv/services/net.dart';
import 'package:my_tv/services/store.dart';
import 'package:my_tv/theme/theme.dart';

class _FakeJio extends JioClient {
  final log = <String>[];
  bool inside = false;
  bool tooManyDevices = false;
  String? sendError;

  @override
  Future<bool> signedIn() async => inside;
  @override
  Future<void> sendCode(String phone) async {
    log.add('send $phone');
    if (sendError case final e?) throw JioError(e);
  }

  @override
  Future<bool> verifyCode(String phone, String code) async {
    log.add('verify $phone $code');
    if (code == '000000') throw const JioError('Verify OTP failed (400)');
    return inside = !tooManyDevices;
  }

  @override
  Future<void> signOutOthers() async {
    log.add('others');
    inside = true;
  }

  @override
  Future<void> signOut() async => inside = false;
  @override
  Future<List<Channel>> channels() async =>
      const [Channel(id: 'jio:1', source: Source.jio, name: 'One', url: 'jio:1')];
  @override
  Future<Map<String, List<Programme>>> guide(Iterable<Channel> channels) async => const {};
}

class _NoStore extends Store {
  _NoStore() : super(Directory.systemTemp);
  @override
  Future<void> save(AppSettings settings) async {}
}

void main() {
  late _FakeJio jio;
  late AppState state;

  Future<void> open(WidgetTester tester, {bool isTv = false}) async {
    tester.view.physicalSize = isTv ? const Size(960, 540) : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    jio = _FakeJio();
    state = AppState(
      net: Net(Directory.systemTemp),
      store: _NoStore(),
      isTv: isTv,
      jio: jio,
      settings: const AppSettings(samsungEnabled: false, iptvEnabled: false),
    );
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: appTheme(), home: const Scaffold(body: SettingsScreen())),
    ));
    await tester.tap(find.text('Sign in to JioTV'));
    await tester.pumpAndSettle();
  }

  Future<void> toCode(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), '9876543210');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
  }

  testWidgets('number, code, signed in, signed out', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '98765');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your 10-digit Jio number.'), findsOneWidget);
    expect(jio.log, isEmpty);
    await toCode(tester);
    expect(find.textContaining('+91 9876543210'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(jio.log, ['send 9876543210', 'verify 9876543210 123456']);
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.channels.single.name, 'One');

    await tester.tap(find.text('Sign out of JioTV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(state.channels, isEmpty);
    expect(find.text('Sign in to JioTV'), findsOneWidget);
  });

  testWidgets('errors are shown and can be retried', (tester) async {
    await open(tester);
    jio.sendError = 'Send OTP failed (503)';
    await toCode(tester);
    expect(find.text('Send OTP failed (503)'), findsOneWidget);
    jio.sendError = null;
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '000000');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Verify OTP failed (400)'), findsOneWidget);
    expect(state.jioSignedIn, false);
    await tester.tap(find.text('Change number'));
    await tester.pumpAndSettle();
    expect(find.text('Send code'), findsOneWidget);
  });

  testWidgets('too many devices: others are only signed out when asked', (tester) async {
    await open(tester);
    jio.tooManyDevices = true;
    await toCode(tester);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Too many devices'), findsOneWidget);
    expect(jio.log, isNot(contains('others')));
    await tester.tap(find.text('Sign out other devices'));
    await tester.pumpAndSettle();
    expect(state.jioSignedIn, true);
  });

  testWidgets('works with a TV remote', (tester) async {
    await open(tester, isTv: true);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'jio-phone');
    await tester.enterText(find.byType(TextField), '9876543210');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('jio-phone'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(jio.log, ['send 9876543210']);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'jio-code');
    expect(tester.takeException(), isNull);
  });
}
