import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Widget tests run with the device setting "remove animations" on, so that endless ones (live
/// bars, shimmer) don't keep `pumpAndSettle` waiting. motion_test.dart turns them back on.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() {
    // Plain tests have no binding, and must not get one: it blocks real connections.
    if (BindingBase.debugBindingType() == null) return;
    TestWidgetsFlutterBinding.instance.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
  });
  await testMain();
}
