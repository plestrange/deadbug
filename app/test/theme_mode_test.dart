import 'dart:math' as math;

import 'package:deadbug/config.dart';
import 'package:deadbug/auth/auth.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/screens/account_menu.dart';
import 'package:deadbug/screens/workouts_screen.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:deadbug/theme.dart';
import 'package:deadbug/theme_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('follows the system until a choice is saved, then keeps it', () async {
    expect(await loadThemeMode(), ThemeMode.system);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(themeModeProvider.notifier).set(ThemeMode.dark);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(await loadThemeMode(), ThemeMode.dark); // next time the app opens
  });

  testWidgets('choosing Light in the menu switches the app', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutsProvider.overrideWith((ref) => Stream.value([])),
          unfinishedSessionsProvider.overrideWith((ref) => []),
        ],
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: ref.watch(themeModeProvider),
            home: const WorkoutsScreen(),
          ),
        ),
      ),
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();
    Brightness shown() =>
        Theme.of(tester.element(find.byType(AppBar))).brightness;
    expect(shown(), Brightness.dark); // following the system

    await tester.tap(find.byTooltip('Settings')); // a dev build: no sign-in
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'Light'),
    );
    await tester.pumpAndSettle();
    expect(shown(), Brightness.light);
    expect(await tester.runAsync(loadThemeMode), ThemeMode.light);
  });

  for (final email in [null, 'me@example.com']) {
    testWidgets('the menu ends with the build number '
        '(${email == null ? 'signed out' : 'signed in'})', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workoutsProvider.overrideWith((ref) => Stream.value([])),
            unfinishedSessionsProvider.overrideWith((ref) => []),
            signedInEmailProvider.overrideWithValue(email),
          ],
          child: const MaterialApp(home: WorkoutsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AccountMenu));
      await tester.pumpAndSettle();
      final label = find.text(Config.buildLabel);
      expect(label, findsOneWidget);
      // Its entry is the lowest in the menu; dividers and items without
      // text count too.
      final entries = find.byWidgetPredicate((w) => w is PopupMenuEntry);
      double top(Element e) =>
          (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
      final lowest = entries.evaluate().map(top).reduce(math.max);
      expect(
        top(find.ancestor(of: label, matching: entries).evaluate().single),
        lowest,
      );
    });
  }
}
