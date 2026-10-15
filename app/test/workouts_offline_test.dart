import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('the workout list and templates are cached for offline use', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    var online = true;
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (!online) throw http.ClientException('no signal');
        if (request.url.path == '/workouts') {
          return http.Response(
            jsonEncode([
              {'id': 'w1', 'name': 'PT routine', 'notes': null},
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode({'workout_id': 'w1', 'name': 'PT routine', 'blocks': []}),
          200,
        );
      }),
    );
    ProviderContainer container() => ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        localStoreProvider.overrideWithValue(
          LocalStore(SharedPreferencesAsync()),
        ),
      ],
    );

    final first = container();
    expect(
      (await first.read(workoutsProvider.future)).single.name,
      'PT routine',
    );
    // Templates are cached in the background; wait until it's there.
    final store = first.read(localStoreProvider);
    for (var i = 0; i < 100 && await store.template('w1') == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    first.dispose();

    online = false;
    final offline = container();
    expect(
      (await offline.read(workoutsProvider.future)).single.name,
      'PT routine',
    );
    final started = await offline.read(sessionRepositoryProvider).start('w1');
    expect(started.name, 'PT routine');
    offline.dispose();
  });
}
