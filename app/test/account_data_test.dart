import 'dart:io';

import 'package:deadbug/account_scope.dart';
import 'package:deadbug/messenger.dart';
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
    await prefs.setString('loops', '[]');
    await prefs.setString('map_key', 'made-up');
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
        'loops',
        'map_key',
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

  test('every stored key is either the device\'s or handled on a switch', () {
    // Each key or prefix the app stores under, as written in lib/.
    final found = <String>{};
    final named = RegExp(
      r"""(?:Key|Prefix|key|_key|prefix)\s*=\s*'([a-z_]+[:_]?)'""",
    );
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final m in named.allMatches(file.readAsStringSync())) {
        found.add(m[1]!);
      }
    }
    expect(found, contains('session:'), reason: 'the scan finds keys');
    expect(found, contains('folded_folders_'));
    final unknown = [
      for (final key in found)
        if (LocalStore.kindOf(key) == 'kept' &&
            !LocalStore.deviceKeys.contains(key))
          key,
    ];
    expect(
      unknown,
      isEmpty,
      reason:
          'add each to LocalStore: account data, an account copy, or '
          'deviceKeys',
    );
  });

  test(
    "an app taken down for its account can't write into the next one's",
    () async {
      final aStore = LocalStore(prefs, 'a');
      await aStore.saveHistory({
        'sessions': <Object>[],
      }); // no owner yet: written
      expect(await prefs.containsKey('history'), isTrue);

      await LocalStore().useAccount('a');
      await aStore.saveWorkouts([1]);
      expect(await prefs.getString('workouts'), '[1]');

      await LocalStore().useAccount('b');
      // A's fetches landing late, and a save from A's app.
      await aStore.saveHistory({
        'sessions': ['a'],
      });
      await aStore.saveWorkouts([2]);
      await aStore.saveSetting('weight_unit', 'kg');
      await aStore.saveOutbox({});
      await aStore.deleteSession('s1');
      for (final key in ['history', 'workouts', 'weight_unit', 'outbox']) {
        expect(await prefs.containsKey(key), isFalse, reason: key);
      }

      await LocalStore(prefs, 'b').saveWorkouts([3]);
      expect(await prefs.getString('workouts'), '[3]');
    },
  );

  test(
    'a write started during a switch never lands in the next account',
    () async {
      await LocalStore().useAccount('a');
      final aStore = LocalStore(prefs, 'a');
      // One just before the switch, one during it.
      final before = aStore.saveWorkouts([1]);
      final switching = LocalStore().useAccount('b');
      final during = aStore.saveHistory({'sessions': <Object>[]});
      await Future.wait([before, switching, during]);
      expect(await prefs.containsKey('workouts'), isFalse);
      expect(await prefs.containsKey('history'), isFalse);
    },
  );

  test(
    "a value of a type it can't move fails the switch, losing nothing",
    () async {
      final odd = _OddPrefs();
      await odd.setString('local_owner', 'a');
      await odd.setString('session:s1', 'kept');
      await expectLater(LocalStore(odd).useAccount('b'), throwsStateError);
      expect(await odd.getString('session:s1'), 'kept');
      expect(await odd.getString('local_owner'), 'a');
    },
  );

  testWidgets('a message waits for the messenger to be on screen', (
    tester,
  ) async {
    final key = GlobalKey<ScaffoldMessengerState>();
    await tester.pumpWidget(
      const MaterialApp(home: CircularProgressIndicator()),
    );
    showWhenReady('Signed out', messenger: key);
    await tester.pump();
    expect(find.text('Signed out'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(scaffoldMessengerKey: key, home: const Scaffold()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Signed out'), findsOneWidget);
  });

  group('AccountScope', () {
    testWidgets('someone else signing in switches and rebuilds the app; '
        'signing out keeps it', (tester) async {
      final changes = ChangeNotifier();
      String? account = 'a';
      final prepared = <String>[];
      final built = <String?>[];
      await tester.pumpWidget(
        AccountScope(
          loaded: 'a',
          account: () => account,
          changes: changes,
          prepare: (who) async => prepared.add(who),
          failed: (_, _, _) async => fail('no failure expected'),
          builder: (who) => _Counted(onInit: () => built.add(who)),
        ),
      );
      expect(built, ['a']);

      account = null; // signed out
      changes.notifyListeners();
      await tester.pumpAndSettle();
      account = 'a'; // the same one back
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, isEmpty);
      expect(built, ['a']);

      account = 'b';
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, ['b']);
      expect(built, ['a', 'b'], reason: 'a fresh app, for b');
    });

    testWidgets('the last app is gone before the data is switched', (
      tester,
    ) async {
      final changes = ChangeNotifier();
      String? account = 'a';
      var mounted = 0;
      int? mountedWhenPrepared;
      await tester.pumpWidget(
        AccountScope(
          loaded: 'a',
          account: () => account,
          changes: changes,
          prepare: (_) async => mountedWhenPrepared = mounted,
          failed: (_, _, _) async {},
          builder: (_) =>
              _Counted(onInit: () => mounted++, onDispose: () => mounted--),
        ),
      );
      account = 'b';
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(mountedWhenPrepared, 0);
      expect(mounted, 1);
    });

    testWidgets('a failed switch goes back to the last account and lets '
        'nobody in on its data', (tester) async {
      final changes = ChangeNotifier();
      String? account = 'a';
      final prepared = <String>[];
      final failures = <String>[];
      final built = <String?>[];
      await tester.pumpWidget(
        AccountScope(
          loaded: 'a',
          account: () => account,
          changes: changes,
          prepare: (who) async {
            prepared.add(who);
            if (who == 'b') throw StateError('disk');
          },
          failed: (who, error, _) async {
            failures.add('$who: $error');
            account = null; // signed out
          },
          builder: (who) => _Counted(onInit: () => built.add(who)),
        ),
      );
      account = 'b';
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(prepared, ['b', 'a'], reason: 'switched back');
      expect(failures, ['b: Bad state: disk']);
      expect(built, ['a', 'a'], reason: "a's app again, not b's");
    });
  });
}

/// Storage that hands back a value of a type the switch doesn't know.
class _OddPrefs extends SharedPreferencesAsync {
  @override
  Future<Map<String, Object?>> getAll({Set<String>? allowList}) async => {
    ...await super.getAll(allowList: allowList),
    'session:odd': <Object?>['x'],
  };
}

class _Counted extends StatefulWidget {
  const _Counted({required this.onInit, this.onDispose});
  final VoidCallback onInit;
  final VoidCallback? onDispose;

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
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Text('app'),
  );
}
