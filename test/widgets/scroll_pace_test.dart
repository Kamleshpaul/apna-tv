import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_tv/widgets/scroll_pace.dart';

void main() {
  late Set<int> loaded;
  late ScrollController scroll;

  Future<void> list(WidgetTester tester) {
    loaded = {};
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    return tester.pumpWidget(
      MaterialApp(
        home: ScrollPace(
          child: ListView.builder(
            controller: scroll,
            itemExtent: 100,
            itemCount: 1000,
            itemBuilder: (_, i) => WhenSlow(
              waiting: const SizedBox(),
              child: Builder(
                builder: (_) {
                  loaded.add(i);
                  return Text('$i');
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('cards that fly past load nothing; those it stops at do', (tester) async {
    await list(tester);
    expect(loaded, contains(0));
    for (var i = 0; i < 100; i++) {
      scroll.position.pointerScroll(400);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(loaded.length, lessThan(30));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(find.text('401'), findsOneWidget);
    expect(loaded.length, lessThan(50));
  });

  testWidgets('a step of the mouse wheel loads at once', (tester) async {
    await list(tester);
    scroll.position.pointerScroll(300);
    await tester.pump();
    expect(find.text('8'), findsOneWidget);
    expect(ScrollPace.fast.value, isFalse);
  });

  testWidgets('leaving the page while it scrolls is fine', (tester) async {
    await list(tester);
    scroll.position.pointerScroll(5000);
    await tester.pump();
    expect(ScrollPace.fast.value, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(ScrollPace.fast.value, isFalse);
  });
}
