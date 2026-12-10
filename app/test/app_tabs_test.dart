import 'package:deadbug/screens/app_tabs.dart';
import 'package:deadbug/screens/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<int> tapped;

  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tapped = [];
    await tester.pumpWidget(
      MaterialApp(
        home: AppTabs(
          current: 1,
          onTab: tapped.add,
          child: const Scaffold(key: Key('page'), body: Text('Workouts page')),
        ),
      ),
    );
  }

  testWidgets('a phone has the tabs along the bottom, full width', (
    tester,
  ) async {
    await pump(tester, const Size(400, 800));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(tester.getSize(find.byKey(const Key('page'))).width, 400);
    await tester.tap(find.text('History'));
    expect(tapped, [3]);
  });

  testWidgets('a computer has a rail, and the page in a centred column', (
    tester,
  ) async {
    await pump(tester, const Size(1440, 900));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    final page = tester.getRect(find.byKey(const Key('page')));
    expect(page.width, pageWidth);
    // Centred in the space beside the rail.
    final rail = tester.getRect(find.byType(NavigationRail));
    expect(page.left - rail.right - 1, closeTo(1440 - page.right, 1));
    await tester.tap(find.text('Progress'));
    expect(tapped, [4]);
  });
}
