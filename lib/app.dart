import 'package:flutter/material.dart';

import 'screens/shell.dart';
import 'theme/theme.dart';
import 'widgets/logo.dart';
import 'widgets/scroll_pace.dart';

class ApnaTvApp extends StatelessWidget {
  const ApnaTvApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Apna TV',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    // Above the navigator, so that it also covers a channel that is resumed at start.
    builder: (context, child) => LogoIntro(child: ScrollPace(child: child!)),
    home: const Shell(),
  );
}
