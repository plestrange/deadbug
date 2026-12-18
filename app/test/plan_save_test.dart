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
  late bool fetchFails;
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
    fetchFails = false;
    now = DateTime(2026, 12, 7, 0, 5);
    final client = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.method == 'GET') {
          fetches++;
          if (fetchFails) return http.Response('{"detail": "Down"}', 503);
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
        if (body['base'] == 'v-old') {
          return http.Response(jsonEncode(stale), 409);
        }
        return http.Response(
          jsonEncode(
            request.url.path == '/schedule/template'
                ? {'slots': <dynamic>[], 'template_version': 'v-saved'}
                : {
                    'id': 'p1',
                    'version': 'v-saved',
                    'name': body['name'],
                    'starts_on': body['starts_on'],
                    'weeks': body['weeks'],
                    'items': <dynamic>[],
                  },
          ),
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

  test('its own save\'s version is kept, even if the refetch fails', () async {
    fetchFails = true;
    expect(await plan().saveTemplate([], base: 'v-latest'), isNull);
    expect(container.read(scheduleProvider).value!.templateVersion, 'v-saved');
    final draft = RunPlanDraft(
      id: 'p1',
      name: 'Base build',
      startsOn: DateTime(2026, 12, 13),
      weeks: [emptyWeek()],
      today: DateTime(2026, 12, 7),
    );
    expect(await plan().saveRunPlan(draft), isNull);
    expect(
      container.read(scheduleProvider).value!.runPlan('p1')!.version,
      'v-saved',
    );
  });

  test('on the Plan tab, the stale message has no editor to leave', () async {
    final draft = RunPlanDraft(
      id: 'p1',
      name: 'Base build',
      startsOn: DateTime(2026, 11, 29),
      weeks: [emptyWeek()],
      today: DateTime(2026, 12, 7),
      isNew: false,
      base: 'v-old',
    );
    final error = await plan().saveRunPlan(draft, fromEditor: false);
    expect(error, contains('try again'));
    expect(error, isNot(contains('Leave')));
    expect(await plan().saveRunPlan(draft), contains('Leave without saving'));
  });

  test(
    'a save from an out-of-date copy says so, and fetches the latest',
    () async {
      final before = fetches;
      final error = await plan().saveTemplate([], base: 'v-old');
      expect(error, contains('changed elsewhere'));
      await pumpEventQueue();
      expect(fetches, before + 1);
    },
  );
}
