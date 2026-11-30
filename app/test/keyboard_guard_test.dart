import 'package:deadbug/screens/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a keyboard only shrinks the page while you type', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1
      // Android says a keyboard is up, though nothing is being typed in.
      ..viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: KeyboardOnlyWhileTyping(
          child: Scaffold(
            body: Column(
              children: [
                TextField(),
                Expanded(child: SizedBox.expand(key: Key('page'))),
              ],
            ),
          ),
        ),
      ),
    );
    double bottom() => tester.getRect(find.byKey(const Key('page'))).bottom;

    expect(bottom(), 800); // full height: the report is ignored

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(bottom(), 500); // typing: room for the keyboard

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(bottom(), 800);
  });
}
