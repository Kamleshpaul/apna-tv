import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/app_state.dart';
import 'core/net.dart';
import 'core/store.dart';
import 'jio/jio_client.dart';
import 'ui/logo.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dirs = await Future.wait([getApplicationSupportDirectory(), getApplicationCacheDirectory()]);
  final store = Store(dirs[0]);
  final features = (await DeviceInfoPlugin().androidInfo).systemFeatures;
  final isTv = features.contains('android.software.leanback') || features.contains('android.hardware.type.television');
  final state = AppState(
    net: Net(Directory(p.join(dirs[1].path, 'sources'))),
    store: store,
    isTv: isTv,
    jio: JioClient(),
    settings: await store.load(),
  );
  runApp(AppScope(state: state, child: const MyTvApp()));
  unawaited(state.refresh());
}

class MyTvApp extends StatelessWidget {
  const MyTvApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Apna TV',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    // Above the navigator, so that it also covers a channel that is resumed at start.
    builder: (context, child) => LogoIntro(child: child!),
    home: const Shell(),
  );
}
