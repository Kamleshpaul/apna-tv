import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/widgets/pressable.dart';

void main() {
  testWidgets('OK held on a remote that does not repeat keys counts as a long press', (tester) async {
    final done = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Pressable(
          autofocus: true,
          onTap: () => done.add('tap'),
          onLongPress: () => done.add('long'),
          builder: (_, _) => const Text('x'),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(done, ['tap']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 650)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(done, ['tap', 'long']);
  });
}
