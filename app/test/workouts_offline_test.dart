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

import 'flow_test.dart' show block, exercise;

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
          jsonEncode({
            'workout_id': 'w1',
            'name': 'PT routine',
            'blocks': <dynamic>[],
          }),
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

  group('with a server that has trouble', () {
    late LocalStore store;
    late ProviderContainer container;
    var body = '{"detail": "trouble"}';
    var status = 500;

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      store = LocalStore(SharedPreferencesAsync());
      status = 500;
      body = '{"detail": "trouble"}';
      container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(
            ApiClient(
              baseUrl: 'http://api',
              apiKey: 'key',
              httpClient: MockClient((_) async => http.Response(body, status)),
            ),
          ),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
    });

    test('a workout shows from the phone\'s copy', () async {
      await store.saveWorkouts([
        {'id': 'w1', 'name': 'PT', 'notes': 'Slowly'},
        {'id': 'w2', 'name': 'Legs', 'notes': null},
      ]);
      for (final id in ['w1', 'w2']) {
        await store.saveTemplate({
          'workout_id': id,
          'name': id,
          'blocks': [
            {
              ...block('Core', 'circuit', 3, [exercise('Bug', targetReps: 8)]),
              'source_block_id': 'core',
            },
          ],
        });
      }
      container.listen(shownWorkoutProvider('w1'), (_, _) {});
      container.listen(savedWorkoutProvider('w1'), (_, _) {});
      await container.read(savedWorkoutProvider('w1').future);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final w = container.read(shownWorkoutProvider('w1'));
      expect(w.hasError, isFalse);
      expect((w.requireValue.name, w.requireValue.notes), ('PT', 'Slowly'));
      final placement = w.requireValue.placements.single;
      expect(placement.rounds, 3);
      expect(placement.block.usedIn, ['PT', 'Legs']);
      expect(placement.block.exercises.single.targetLabel, '8 reps');
      // Not in the list: archived, or an older version.
      expect(await container.read(savedWorkoutProvider('w3').future), isNull);
    });

    test('the saved list stays', () async {
      await store.saveWorkouts([
        {'id': 'w1', 'name': 'PT', 'notes': null},
      ]);
      container.listen(workoutsProvider, (_, _) {});
      await container.read(workoutsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final list = container.read(workoutsProvider);
      expect(list.hasError, isFalse);
      expect(list.requireValue.single.name, 'PT');
    });

    test('units are as remembered, then as the account says', () async {
      await SharedPreferencesAsync().setString(distanceUnitKey, 'mi');
      container.listen(distanceUnitProvider, (_, _) {});
      expect(await container.read(distanceUnitProvider.future), 'mi');

      status = 200;
      body = '{"default_distance_unit": "km"}';
      container.invalidate(meProvider);
      await container.read(meProvider.future);
      expect(await container.read(distanceUnitProvider.future), 'km');
      expect(await SharedPreferencesAsync().getString(distanceUnitKey), 'km');
    });
  });
}
