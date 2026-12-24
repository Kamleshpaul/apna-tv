import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart' show CachedNetworkImageProvider;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'providers/app_state.dart';
import 'services/browser_player.dart';
import 'services/jio/jio_client.dart';
import 'services/net.dart';
import 'services/pictures.dart';
import 'services/store.dart';
import 'services/tv_player.dart';
import 'services/updater.dart';
import 'theme/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The wallpaper runs on behind the clock and the phone's own buttons.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  if (onDesktop) BrowserPlayer.setUp();
  if (onWindows) {
    MediaKit.ensureInitialized();
    HardwareKeyboard.instance.addHandler((e) {
      if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.f11) return false;
      unawaited(const MethodChannel('my_tv/window').invokeMethod<void>('fullscreen'));
      return true;
    });
  }
  final dirs = await Future.wait([getApplicationSupportDirectory(), getApplicationCacheDirectory()]);
  final store = Store(dirs[0]);
  final isTv = onDesktop || await _isTelevision();
  lite = isTv && !onDesktop;
  if (lite) {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20; // half; memory is short too
    // Flutter takes the keys of some remotes (HDMI-CEC, phone apps) for an on-screen keyboard's, and
    // would then not show where the remote is.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }
  CachedNetworkImageProvider.defaultCacheManager = pictureCache(most: lite ? 600 : 1500); // TVs have little storage
  final state = AppState(
    net: Net(Directory(p.join(dirs[1].path, 'sources'))),
    store: store,
    isTv: isTv,
    jio: JioClient(),
    updater: onDesktop ? null : Updater(isTv: isTv, dir: dirs[1]),
    settings: await store.load(),
  );
  runApp(AppScope(state: state, child: const ApnaTvApp()));
  unawaited(state.refresh());
}

Future<bool> _isTelevision() async {
  final features = (await DeviceInfoPlugin().androidInfo).systemFeatures;
  return features.contains('android.software.leanback') || features.contains('android.hardware.type.television');
}
