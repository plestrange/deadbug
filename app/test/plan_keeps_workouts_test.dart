import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart' show clockProvider;
import 'package:deadbug/plan/plan_providers.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'session_repository_test.dart' show FakeServer;

/// Loading the plan keeps its workouts on the phone, so Start from the plan
/// doesn't wait on the API (2026-12-21).
void main() {
  late ProviderContainer container;
  late bool online;
  late List<String> fetched;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    online = true;
    fetched = [];
    final client = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (!online) throw http.ClientException('no signal');
        final path = request.url.path;
        if (path == '/schedule') {
          return http.Response(
            jsonEncode({
              'slots': [
                {
                  'id': 's1',
                  'weekday': 0, // Mondays: today
                  'position': 0,
                  'kind': 'workout',
                  'workout': {
                    'id': 'w1',
                    'name': 'PT routine',
                    'version_ids': ['w1'],
                  },
                  'active_from': '2026-11-01',
                },
              ],
              'days': <dynamic>[],
              'run_plans': <dynamic>[],
            }),
            200,
          );
        }
        if (path.endsWith('/session-template')) {
          fetched.add(path);
          return http.Response(jsonEncode(FakeServer.template), 200);
        }
        return http.Response('{"detail": "unexpected"}', 500);
      }),
    );
    container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(client),
        localStoreProvider.overrideWithValue(
          LocalStore(SharedPreferencesAsync()),
        ),
        clockProvider.overrideWithValue(() => DateTime(2026, 12, 7, 6, 50)),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test(
    'today\'s workout starts without signal once the plan has loaded',
    () async {
      await container.read(scheduleProvider.future);
      await settle();
      expect(fetched, ['/workouts/w1/session-template']);

      online = false;
      final session = await container
          .read(sessionRepositoryProvider)
          .start('w1');
      expect(session.name, 'PT routine');
    },
  );
}
