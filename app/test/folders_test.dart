import 'package:deadbug/folders/folders.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const pt = Folder(id: 'f1', name: 'PT');
const strength = Folder(id: 'f2', name: 'strength');

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<void> pump(
    WidgetTester tester,
    List<(String, Folder?)> items, {
    String? first,
    bool manage = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                FolderSections<(String, Folder?)>(
                  list: 'workouts',
                  items: items,
                  folderOf: (i) => i.$2,
                  itemBuilder: (i) => Text(i.$1),
                  first: first,
                  manage: manage,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double y(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text, findRichText: true)).dy;

  testWidgets('no folders: just the list', (tester) async {
    await pump(tester, [('PT routine', null), ('Legs day', null)]);
    expect(find.text('Not in a folder', findRichText: true), findsNothing);
    expect(find.text('PT routine'), findsOneWidget);
  });

  testWidgets('folders A to Z, then the rest; tap a heading to fold it', (
    tester,
  ) async {
    await pump(tester, [
      ('PT + Legs', strength),
      ('Old routine', null),
      ('PT routine', pt),
      ('PT + Hinge', strength),
    ]);
    final top = [
      'PT  1',
      'PT routine',
      'strength  2',
      'PT + Legs',
      'PT + Hinge',
      'Not in a folder  1',
      'Old routine',
    ].map((t) => y(tester, t)).toList();
    expect(top, [...top]..sort());

    await tester.tap(find.text('strength  2', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('PT + Legs'), findsNothing);
    expect(find.text('PT routine'), findsOneWidget);

    // Remembered on this device.
    expect(
      await SharedPreferencesAsync().getStringList('folded_folders_workouts'),
      ['f2'],
    );
    await pump(tester, [('PT + Legs', strength)]);
    expect(find.text('PT + Legs'), findsNothing);
  });

  testWidgets('a folder heading can be renamed or deleted', (tester) async {
    await pump(tester, [('PT routine', pt)]);
    await tester.tap(find.byTooltip('Folder options'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete folder'), findsOneWidget);
  });

  testWidgets('a picker lists the workout\'s folder first and open', (
    tester,
  ) async {
    await SharedPreferencesAsync().setStringList('folded_folders_workouts', [
      'f2',
    ]);
    final items = [('PT routine', pt), ('PT + Legs', strength)];
    await pump(tester, items, first: 'f2', manage: false);
    // Folded on the list, but open here, and above PT.
    expect(find.text('PT + Legs'), findsOneWidget);
    expect(y(tester, 'strength  1'), lessThan(y(tester, 'PT  1')));
    // No Rename or Delete in a picker.
    expect(find.byTooltip('Folder options'), findsNothing);
    // Opening it wasn't remembered.
    expect(
      await SharedPreferencesAsync().getStringList('folded_folders_workouts'),
      ['f2'],
    );

    // A tap folds it, as it was shown open.
    await tester.tap(find.text('strength  1', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('PT + Legs'), findsNothing);
    expect(
      await SharedPreferencesAsync().getStringList('folded_folders_workouts'),
      ['f2'],
    );
    // And another opens it, remembered.
    await tester.tap(find.text('strength  1', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('PT + Legs'), findsOneWidget);
    expect(
      await SharedPreferencesAsync().getStringList('folded_folders_workouts'),
      isEmpty,
    );
  });
}
