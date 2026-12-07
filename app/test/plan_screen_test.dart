import 'dart:async';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/plan/plan.dart';
import 'package:deadbug/plan/plan_providers.dart';
import 'package:deadbug/plan/plan_screen.dart';
import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'flow_test.dart' show block, exercise;
import 'plan_test.dart' show wed, weekly;

class _Weekly extends ScheduleNotifier {
  @override
  Future<Schedule> build() async => weekly;
}

void main() {
  /// Wednesday, with Hinge done today on this phone. Monday's Legs and
  /// Tuesday's run are for [history] to tell.
  Future<void> open(WidgetTester tester, Future<History> history) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient(
        (_) async => throw http.ClientException('offline'),
      ),
    );
    final store = LocalStore(SharedPreferencesAsync());
    final repo = SessionRepository(api, store);
    final hinge = Session.start({
      'workout_id': 'hinge-1',
      'name': 'PT + Hinge',
      'default_weight_unit': 'lb',
      'blocks': [
        block('Core', 'circuit', 1, [exercise('Dead bug', targetReps: 8)]),
      ],
    }, now: wed.add(const Duration(hours: 7)))..completeAsPlanned();
    await repo.save(hinge, sync: false);
    // As listed last time the app was open, before Hinge.
    await store.saveHistory({'sessions': [], 'activities': []});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          localStoreProvider.overrideWithValue(store),
          sessionRepositoryProvider.overrideWithValue(repo),
          todayProvider.overrideWithValue(wed),
          scheduleProvider.overrideWith(_Weekly.new),
          historyProvider.overrideWith((ref) => history),
        ],
        child: const MaterialApp(home: PlanScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('nothing is called missed until the history is known', (
    tester,
  ) async {
    final history = Completer<History>();
    await open(tester, history.future);
    expect(find.text('PT + Hinge'), findsOneWidget);
    expect(find.text('Missed'), findsNothing);
    expect(find.text('Start'), findsNothing); // done today, the phone knows

    // Nothing done on Monday or Tuesday after all.
    history.complete(History(const []));
    await tester.pumpAndSettle();
    expect(find.text('Missed'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
  });

  testWidgets('without signal nothing is called missed', (tester) async {
    await open(tester, Future.value(History(const [], offline: true)));
    expect(find.text('PT + Hinge'), findsOneWidget);
    expect(find.text('Missed'), findsNothing);
  });
}
