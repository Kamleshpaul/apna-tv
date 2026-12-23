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

  testWidgets('a click takes the focus along where the focus is shown', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    final focused = <String>{};
    Widget item(String name) => Pressable(
      autofocus: name == 'a',
      onTap: () {},
      builder: (_, on) {
        on ? focused.add(name) : focused.remove(name);
        return Text(name);
      },
    );
    await tester.pumpWidget(MaterialApp(home: Column(children: [item('a'), item('b')])));
    await tester.pump();
    expect(focused, {'a'});
    await tester.tap(find.text('b'));
    await tester.pump();
    expect(focused, {'b'});
  });
}
