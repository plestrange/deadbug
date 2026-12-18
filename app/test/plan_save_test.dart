import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/plan/plan_providers.dart';
import 'package:deadbug/plan/run_plan.dart';
import 'package:deadbug/history/history.dart' show clockProvider;
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Saving the weekly template or a running plan: the version it was opened
/// from goes with it, and the day it's saved on.
void main() {
  late ProviderContainer container;
  late List<Map<String, dynamic>> puts;
  late int fetches;
  var now = DateTime(2026, 12, 7, 0, 5); // just past midnight

  const stale = {
    'detail': {
      'message': 'This running plan changed since you opened it.',
      'code': 'stale_version',
    },
  };

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    puts = [];
    fetches = 0;
    now = DateTime(2026, 12, 7, 0, 5);
    final client = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.method == 'GET') {
          fetches++;
          return http.Response(
            jsonEncode({
              'slots': <dynamic>[],
              'days': <dynamic>[],
              'run_plans': <dynamic>[],
              'template_version': 'v-latest',
            }),
            200,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        puts.add(body);
        return body['base'] == 'v-old'
            ? http.Response(jsonEncode(stale), 409)
            : http.Response(
                request.url.path == '/schedule/template' ? '[]' : '{}',
                200,
              );
      }),
    );
    container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(client),
        localStoreProvider.overrideWithValue(
          LocalStore(SharedPreferencesAsync()),
        ),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    await container.read(scheduleProvider.future);
  });

  ScheduleNotifier plan() => container.read(scheduleProvider.notifier);

  test('the schedule keeps the template version', () {
    expect(container.read(scheduleProvider).value!.templateVersion, 'v-latest');
  });

  test('the template goes with its base, from the day it is saved', () async {
    expect(await plan().saveTemplate([], base: 'v-latest'), isNull);
    expect(puts.single['base'], 'v-latest');
    expect(puts.single['starting'], '2026-12-07');
  });

  test('a running plan opened yesterday applies from today', () async {
    final draft = RunPlanDraft(
      id: 'p1',
      name: 'Base build',
      startsOn: DateTime(2026, 11, 29),
      weeks: [emptyWeek()],
      today: DateTime(2026, 12, 6), // opened before midnight
      isNew: false,
      base: 'v-latest',
    );
    expect(await plan().saveRunPlan(draft), isNull);
    expect(puts.single['starting'], '2026-12-07');
    expect(puts.single['base'], 'v-latest');
  });

  test(
    'a save from an out-of-date copy says so, and fetches the latest',
    () async {
      final before = fetches;
      final error = await plan().saveTemplate([], base: 'v-old');
      expect(error, contains('changed on another device'));
      await pumpEventQueue();
      expect(fetches, before + 1);
    },
  );
}
