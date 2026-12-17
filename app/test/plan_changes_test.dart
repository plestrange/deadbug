import 'dart:async';
import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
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

/// A plan API whose day saves wait until the test answers them, in order.
class FakePlanApi {
  /// The days the server has saved, by date.
  final days = <String, List<dynamic>>{};

  /// Each day save as it arrives; complete with a status to answer it.
  final saves = <Completer<int>>[];

  /// Every day save that reached the server, in order.
  final saved = <List<String>>[];

  /// While true, each fetch of the plan waits in [fetches] for an answer.
  bool holdFetches = false;
  final fetches = <Completer<int>>[];

  late final client = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/schedule') {
        if (holdFetches) {
          final answer = Completer<int>();
          fetches.add(answer);
          if (await answer.future != 200) {
            return http.Response('{"detail": "Broken"}', 500);
          }
        }
        return http.Response(
          jsonEncode({
            'slots': <Object>[],
            'days': [
              for (final MapEntry(key: date, value: items) in days.entries)
                {'date': date, 'items': items},
            ],
          }),
          200,
        );
      }
      if (request.method == 'PUT' && request.url.path == '/schedule/days') {
        final answer = Completer<int>();
        saves.add(answer);
        final status = await answer.future;
        if (status != 200) {
          return http.Response('{"detail": "Refused"}', status);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final dates = <String>[];
        for (final d in body['days'] as List) {
          final date = (d as Map<String, dynamic>)['date'] as String;
          dates.add(date);
          final items = d['items'] as List?;
          if (items == null) {
            days.remove(date);
          } else {
            days[date] = items;
          }
        }
        saved.add(dates);
        return http.Response('{}', 200);
      }
      return http.Response('{"detail": "unexpected"}', 500);
    }),
  );
}

void main() {
  final monday = DateTime(2026, 12, 14);
  final tuesday = DateTime(2026, 12, 15);
  late FakePlanApi api;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    api = FakePlanApi();
    container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api.client),
        localStoreProvider.overrideWithValue(
          LocalStore(SharedPreferencesAsync()),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(scheduleProvider.future);
  });

  ScheduleNotifier plan() => container.read(scheduleProvider.notifier);
  Set<DateTime> shownDays() =>
      container.read(scheduleProvider).value!.days.keys.toSet();

  /// Answer the next day save, once it arrives.
  Future<void> answer(int status) async {
    while (!api.saves.any((c) => !c.isCompleted)) {
      await pumpEventQueue();
    }
    api.saves.firstWhere((c) => !c.isCompleted).complete(status);
  }

  test('changes save one at a time, in order', () async {
    final first = plan().change({monday: []});
    final second = plan().change({tuesday: []});
    expect(shownDays(), {monday, tuesday}); // both shown at once
    await pumpEventQueue();
    expect(api.saves, hasLength(1)); // the second waits for the first
    await answer(200);
    await answer(200);
    expect(await first, isNull);
    expect(await second, isNull);
    expect(api.saved, [
      ['2026-12-14'],
      ['2026-12-15'],
    ]);
  });

  test('a failed change goes; one made after it stays', () async {
    final first = plan().change({monday: []});
    final second = plan().change({tuesday: []});
    await answer(422);
    expect(await first, 'Refused');
    expect(shownDays(), {tuesday}); // not put back to before both
    await answer(200);
    expect(await second, isNull);
    // Fetched again once the rest are saved: what the server has.
    await pumpEventQueue();
    expect(shownDays(), {tuesday});
    expect(api.days.keys, ['2026-12-15']);
  });

  test('no signal: says so, and the change goes', () async {
    final change = plan().change({monday: []});
    await pumpEventQueue();
    api.saves.single.completeError(http.ClientException('no signal'));
    expect(await change, 'No signal: not changed.');
    expect(shownDays(), isEmpty);
  });

  test('a failed change carried by a later one of the same day', () async {
    final first = plan().change({monday: []});
    final second = plan().change({monday: [], tuesday: []});
    await answer(422);
    // Saved with the second change, so not "not changed".
    expect(await first, isNull);
    expect(shownDays(), {monday, tuesday});
    await answer(200);
    expect(await second, isNull);
    await pumpEventQueue();
    expect(shownDays(), {monday, tuesday});
    expect(api.days.keys, ['2026-12-14', '2026-12-15']);
  });

  test('a change made while fetching after a failure stays', () async {
    api.holdFetches = true;
    final first = plan().change({monday: []});
    await answer(422);
    expect(await first, 'Refused');
    while (api.fetches.isEmpty) {
      await pumpEventQueue();
    }
    final second = plan().change({tuesday: []});
    api.fetches.single.complete(200); // the server has nothing yet
    await pumpEventQueue();
    expect(shownDays(), {tuesday});
    await answer(200);
    expect(await second, isNull);
    expect(shownDays(), {tuesday});
    expect(api.days.keys, ['2026-12-15']);
  });

  test('the fetch after a failure failing keeps what is shown', () async {
    api.holdFetches = true;
    final first = plan().change({monday: []});
    await answer(422);
    while (api.fetches.isEmpty) {
      await pumpEventQueue();
    }
    api.fetches.single.complete(500);
    expect(await first, 'Refused');
    await pumpEventQueue();
    expect(shownDays(), isEmpty);
    expect(container.read(scheduleProvider).hasError, isFalse);
  });

  test('a refresh and a change take turns with the server', () async {
    api.holdFetches = true;
    final refreshed = plan().refresh();
    while (api.fetches.isEmpty) {
      await pumpEventQueue();
    }
    final change = plan().change({monday: []});
    expect(shownDays(), {monday});
    await pumpEventQueue();
    expect(api.saves, isEmpty); // not saved while the fetch is out
    api.fetches.single.complete(200); // read before the change: no Monday
    await refreshed;
    expect(shownDays(), {monday}); // still on top while it saves
    await answer(200);
    expect(await change, isNull);
    expect(shownDays(), {monday});
    expect(api.days.keys, ['2026-12-14']);
  });

  test('a fetch after a change waits for its save', () async {
    final change = plan().change({monday: []});
    api.holdFetches = true;
    final refreshed = plan().refresh();
    await pumpEventQueue();
    expect(api.fetches, isEmpty); // not until the save is answered
    await answer(200);
    expect(await change, isNull);
    while (api.fetches.isEmpty) {
      await pumpEventQueue();
    }
    api.fetches.single.complete(200);
    await refreshed;
    expect(shownDays(), {monday});
  });

  test(
    'at app start, a change waits for the fetch behind the saved plan',
    () async {
      // Opened again: the plan saved on the phone shows at once, and the
      // API's is fetched behind it.
      api.holdFetches = true;
      final reopened = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(api.client),
          localStoreProvider.overrideWithValue(
            LocalStore(SharedPreferencesAsync()),
          ),
        ],
      );
      addTearDown(reopened.dispose);
      await reopened.read(scheduleProvider.future);
      while (api.fetches.isEmpty) {
        await pumpEventQueue();
      }
      final change = reopened.read(scheduleProvider.notifier).change({
        monday: [],
      });
      Set<DateTime> shown() =>
          reopened.read(scheduleProvider).value!.days.keys.toSet();
      await pumpEventQueue();
      expect(api.saves, isEmpty); // not while the fetch is out
      api.fetches.single.complete(200); // read before the change
      await pumpEventQueue();
      expect(shown(), {monday});
      await answer(200);
      expect(await change, isNull);
      expect(shown(), {monday});
      expect(api.days.keys, ['2026-12-14']);
    },
  );
}
