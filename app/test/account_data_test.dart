import 'package:deadbug/account_scope.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late SharedPreferencesAsync prefs;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
  });

  Future<void> fill() async {
    await prefs.setString('session:s1', '{"id":"s1"}');
    await prefs.setString('synced:s1', '3');
    await prefs.setString('pending_save:w1', '{}');
    await prefs.setStringList('outbox', ['s1']);
    await prefs.setString('session_revisions', '{}');
    await prefs.setStringList('finished_without_revision', ['s0']);
    await prefs.setString('template:w1', '{}');
    await prefs.setString('workouts', '[]');
    await prefs.setString('history', '[]');
    await prefs.setString('weight_unit', 'kg');
    await prefs.setBool('folded_folders_workouts', true);
    await prefs.setString('theme_mode', 'dark');
    await prefs.setString('device_id', 'phone');
    await prefs.setInt('plan_reminder_refreshed_at', 5);
  }

  group('LocalStore.useAccount', () {
    test('the first account to sign in owns what is here already', () async {
      await fill();
      await LocalStore().useAccount('a');
      expect(await prefs.getString('local_owner'), 'a');
      expect(await prefs.getString('session:s1'), '{"id":"s1"}');
      expect(await prefs.getString('workouts'), '[]');
      expect(
        (await prefs.getKeys()).where((k) => k.startsWith('aside:')),
        isEmpty,
      );
    });

    test('the same account again changes nothing', () async {
      await fill();
      await LocalStore().useAccount('a');
      final before = await prefs.getAll();
      await LocalStore().useAccount('a');
      expect(await prefs.getAll(), before);
    });

    test('another account: workouts kept aside, copies cleared, device '
        'settings stay', () async {
      await fill();
      await LocalStore().useAccount('a');
      await LocalStore().useAccount('b');

      expect(await prefs.getString('local_owner'), 'b');
      for (final key in [
        'session:s1',
        'synced:s1',
        'pending_save:w1',
        'outbox',
        'session_revisions',
        'finished_without_revision',
        'template:w1',
        'workouts',
        'history',
        'weight_unit',
        'folded_folders_workouts',
      ]) {
        expect(await prefs.containsKey(key), isFalse, reason: key);
      }
      expect(await prefs.getString('aside:a:session:s1'), '{"id":"s1"}');
      expect(await prefs.getStringList('aside:a:outbox'), ['s1']);
      expect(await prefs.getStringList('aside:a:finished_without_revision'), [
        's0',
      ]);
      expect(await prefs.containsKey('aside:a:workouts'), isFalse);

      expect(await prefs.getString('theme_mode'), 'dark');
      expect(await prefs.getString('device_id'), 'phone');
      expect(await prefs.getInt('plan_reminder_refreshed_at'), 5);
    });

    test('switching back brings the first account\'s workouts back', () async {
      await fill();
      await LocalStore().useAccount('a');
      await LocalStore().useAccount('b');
      await prefs.setString('session:s9', 'b-workout');
      await LocalStore().useAccount('a');

      expect(await prefs.getString('local_owner'), 'a');
      expect(await prefs.getString('session:s1'), '{"id":"s1"}');
      expect(await prefs.getStringList('outbox'), ['s1']);
      expect(await prefs.containsKey('session:s9'), isFalse);
      expect(await prefs.getString('aside:b:session:s9'), 'b-workout');
      expect(
        (await prefs.getKeys()).where((k) => k.startsWith('aside:a:')),
        isEmpty,
      );
    });

    test('a switch cut short is finished next time', () async {
      // Put away, but the owner never changed and nothing came back yet.
      await prefs.setString('local_owner', 'b');
      await prefs.setString('aside:a:session:s1', 'a-workout');
      await prefs.setString('aside:b:session:s2', 'b-workout');
      await LocalStore().useAccount('b');
      expect(await prefs.getString('session:s2'), 'b-workout');
      expect(await prefs.containsKey('aside:b:session:s2'), isFalse);
      expect(await prefs.getString('aside:a:session:s1'), 'a-workout');
    });
  });

  group('AccountScope', () {
    testWidgets('someone else signing in switches and rebuilds the app; '
        'signing out keeps it', (tester) async {
      final changes = ChangeNotifier();
      String? account = 'a';
      final prepared = <String>[];
      var builds = 0;
      await tester.pumpWidget(
        AccountScope(
          loaded: 'a',
          account: () => account,
          changes: changes,
          prepare: (who) async => prepared.add(who),
          builder: () => _Counted(onInit: () => builds++),
        ),
      );
      expect(builds, 1);

      account = null; // signed out
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, isEmpty);
      expect(builds, 1);

      account = 'a'; // the same one back
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, isEmpty);
      expect(builds, 1);

      account = 'b';
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, ['b']);
      expect(builds, 2, reason: 'a fresh app, not the last one\'s state');
    });

    testWidgets('a failed switch still lets the new account in', (
      tester,
    ) async {
      final changes = ChangeNotifier();
      String? account;
      var builds = 0;
      await tester.pumpWidget(
        AccountScope(
          loaded: null,
          account: () => account,
          changes: changes,
          prepare: (_) async => throw StateError('disk'),
          builder: () => _Counted(onInit: () => builds++),
        ),
      );
      account = 'b';
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(builds, 2);
      expect(find.byType(_Counted), findsOneWidget);
    });
  });
}

class _Counted extends StatefulWidget {
  const _Counted({required this.onInit});
  final VoidCallback onInit;

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Text('app'),
  );
}
