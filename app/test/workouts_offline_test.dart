import 'dart:async';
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
    // Riverpod pauses a stream provider nobody listens to.
    first.listen(workoutsProvider, (_, _) {});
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
    offline.listen(workoutsProvider, (_, _) {});
    expect(
      (await offline.read(workoutsProvider.future)).single.name,
      'PT routine',
    );
    final started = await offline.read(sessionRepositoryProvider).start('w1');
    expect(started.name, 'PT routine');
    // The saved list stays; the fetch behind it fails for want of signal.
    await expectLater(
      offline.read(fetchedWorkoutsProvider.future),
      throwsA(isA<ApiException>()),
    );
    expect(offline.read(workoutsProvider).value?.single.name, 'PT routine');
    offline.dispose();
  });

  test('the saved list shows before a slow API answers', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final store = LocalStore(SharedPreferencesAsync());
    await store.saveWorkouts([
      {'id': 'w1', 'name': 'Saved PT', 'notes': null},
    ]);
    final answer = Completer<http.Response>();
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.url.path == '/workouts') return answer.future;
        return http.Response('{"detail": "not found"}', 404);
      }),
    );
    final container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        localStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    final names = <List<String>>[];
    container.listen(workoutsProvider, (_, next) {
      if (next case AsyncData(:final value)) {
        names.add([for (final w in value) w.name]);
      }
    });

    await container.read(workoutsProvider.future);
    expect(names, [
      ['Saved PT'],
    ]);

    answer.complete(
      http.Response(
        jsonEncode([
          {'id': 'w2', 'name': 'Fresh PT', 'notes': null},
        ]),
        200,
      ),
    );
    for (var i = 0; i < 100 && names.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(names.last, ['Fresh PT']);
    expect((await store.workouts())!.single['name'], 'Fresh PT');
  });
}
