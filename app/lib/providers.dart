import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/api_client.dart';
import 'models/exercise.dart';
import 'models/workout.dart';
import 'sessions/local_store.dart';
import 'sessions/session_repository.dart';
import 'storage_keys.dart';

export 'storage_keys.dart' show distanceUnitKey;

/// The copy saved on the phone straight away, if there is one, then [fetch]'s
/// once the API answers. If it can't be reached the saved copy stays.
Stream<T> savedThenFetched<T>(
  Future<T?> saved,
  Future<T> Function() fetch,
) async* {
  final copy = await saved;
  if (copy != null) yield copy;
  try {
    yield await fetch();
  } on ApiException catch (e) {
    if (copy == null || !e.isTemporary) rethrow;
  }
}

/// The fetches behind [savedThenFetched] fail straight away instead of
/// retrying, so the saved copy just stays without signal.
Duration? _noRetry(int retryCount, Object error) => null;

/// All your exercises from the API, saved on the phone for next time.
final fetchedExercisesProvider = FutureProvider<List<dynamic>>((ref) async {
  final json = await ref.watch(apiClientProvider).get('/exercises') as List;
  await ref.watch(localStoreProvider).saveExercises(json);
  return json;
}, retry: _noRetry);

/// Exercises matching a search ('' = all). The whole list shows the saved
/// copy first, since the API can take a few seconds to wake up.
final exercisesProvider = StreamProvider.family<List<Exercise>, String>((
  ref,
  search,
) {
  List<Exercise> parse(List<dynamic> json) => [
    for (final e in json) Exercise.fromJson(e as Map<String, dynamic>),
  ];
  if (search.isEmpty) {
    return savedThenFetched(
      ref
          .watch(localStoreProvider)
          .exercises()
          .then((j) => j == null ? null : parse(j)),
      () async => parse(await ref.watch(fetchedExercisesProvider.future)),
    );
  }
  return Stream.fromFuture(
    ref
        .watch(apiClientProvider)
        .get('/exercises', query: {'search': search})
        .then((json) => parse(json as List)),
  );
});

final exerciseProvider = FutureProvider.family<Exercise, String>((
  ref,
  id,
) async {
  final json = await ref.watch(apiClientProvider).get('/exercises/$id');
  return Exercise.fromJson(json as Map<String, dynamic>);
});

/// Your workouts from the API. Also saves the list and each workout's
/// session template, so they can be shown and started offline later.
final fetchedWorkoutsProvider = FutureProvider<List<dynamic>>((ref) async {
  final json = await ref.watch(apiClientProvider).get('/workouts') as List;
  await ref.watch(localStoreProvider).saveWorkouts(json);
  unawaited(
    ref.read(sessionRepositoryProvider).cacheTemplates([
      for (final w in json) w['id'] as String,
    ]),
  );
  return json;
}, retry: _noRetry);

/// Your workouts: the copy saved on the phone first, since the API can take
/// a few seconds to wake up, then the API's.
final workoutsProvider = StreamProvider<List<WorkoutSummary>>((ref) {
  List<WorkoutSummary> parse(List<dynamic> json) => [
    for (final w in json) WorkoutSummary.fromJson(w as Map<String, dynamic>),
  ];
  return savedThenFetched(
    ref
        .watch(localStoreProvider)
        .workouts()
        .then((j) => j == null ? null : parse(j)),
    () async => parse(await ref.watch(fetchedWorkoutsProvider.future)),
  );
});

/// Your archived workouts, for bringing one back. Needs signal.
final archivedWorkoutsProvider = FutureProvider<List<WorkoutSummary>>((
  ref,
) async {
  final json = await ref
      .watch(apiClientProvider)
      .get('/workouts', query: {'include_archived': 'true'});
  return [
    for (final w in json as List)
      if (w['archived_at'] != null)
        WorkoutSummary.fromJson(w as Map<String, dynamic>),
  ];
});

/// A workout version's blocks, rounds and exercises (its session template),
/// from the phone when it's there, so the Workouts list fills in offline.
final workoutTemplateProvider =
    FutureProvider.family<Map<String, dynamic>?, String>(
      (ref, id) => ref.watch(sessionRepositoryProvider).templateFor(id),
    );

final workoutProvider = FutureProvider.family<Workout, String>((ref, id) async {
  final json = await ref.watch(apiClientProvider).get('/workouts/$id');
  return Workout.fromJson(json as Map<String, dynamic>);
});

/// A workout put together from what's on the phone: the Workouts list and
/// the session templates. Null unless it's in the list, so it's always a
/// current one that isn't archived.
final savedWorkoutProvider = FutureProvider.autoDispose
    .family<Workout?, String>((ref, id) async {
      final store = ref.watch(localStoreProvider);
      final list = [
        for (final w in await store.workouts() ?? const [])
          WorkoutSummary.fromJson(w as Map<String, dynamic>),
      ];
      final summary = list.where((w) => w.id == id).firstOrNull;
      final template = await store.template(id);
      if (summary == null || template == null) return null;
      // Which workouts each block is in.
      final usedIn = <String, List<String>>{};
      for (final w in list) {
        final blocks = (await store.template(w.id))?['blocks'] as List? ?? [];
        for (final source in {for (final b in blocks) b['source_block_id']}) {
          if (source != null) (usedIn[source as String] ??= []).add(w.name);
        }
      }
      return Workout(
        id: id,
        name: summary.name,
        notes: summary.notes,
        isCurrent: true,
        placements: [
          for (final b in template['blocks'] as List)
            Placement(
              block: Block(
                id: (b['source_block_id'] ?? '') as String,
                name: b['name'] as String,
                flow: b['flow'] as String,
                rounds: b['rounds'] as int,
                usedIn: usedIn[b['source_block_id']] ?? const [],
                exercises: [
                  for (final e in b['exercises'] as List)
                    BlockExercise.fromJson(e as Map<String, dynamic>),
                ],
              ),
            ),
        ],
      );
    });

/// The workout to show: the phone's copy straight away, then the API's. If
/// it can't be reached the phone's copy stays.
final shownWorkoutProvider = Provider.autoDispose
    .family<AsyncValue<Workout>, String>((ref, id) {
      final fresh = ref.watch(workoutProvider(id));
      final error = fresh.error;
      if (error != null && !(error is ApiException && error.isTemporary)) {
        return fresh;
      }
      if (fresh.hasValue) return AsyncData(fresh.requireValue);
      final saved = ref.watch(savedWorkoutProvider(id));
      if (saved.value case final workout?) return AsyncData(workout);
      return saved.isLoading ? const AsyncLoading() : fresh;
    });

/// Your current blocks, for "add an existing block".
final blocksProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final json = await ref.watch(apiClientProvider).get('/blocks');
  return (json as List).cast<Map<String, dynamic>>();
});

/// Your account, including the default weight unit.
final meProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  return await ref.watch(apiClientProvider).get('/me') as Map<String, dynamic>;
});

/// A unit from your account, or as this phone remembers it until the account
/// has loaded.
Future<String> _unit(
  LocalStore store,
  Map<String, dynamic>? me,
  String key,
  String Function(Map<String, dynamic> me) read, {
  required String unknown,
}) async {
  String? saved;
  try {
    final prefs = SharedPreferencesAsync();
    saved = await prefs.getString(key);
    if (me != null && saved != read(me)) await store.saveSetting(key, read(me));
  } catch (_) {
    // Not remembered; still right once the account loads.
  }
  return me != null ? read(me) : saved ?? unknown;
}

/// The unit you see weights in: your account's choice, remembered on this
/// device so it's right before the account loads. Pounds until it's known.
final weightUnitProvider = FutureProvider<String>(
  (ref) => _unit(
    ref.read(localStoreProvider),
    ref.watch(meProvider).value,
    weightUnitKey,
    (me) => me['default_weight_unit'] as String? ?? 'lb',
    unknown: 'lb',
  ),
);

/// The unit you see distances in, "mi" or "km": like [weightUnitProvider].
final distanceUnitProvider = FutureProvider<String>(
  (ref) => _unit(
    ref.read(localStoreProvider),
    ref.watch(meProvider).value,
    distanceUnitKey,
    (me) => me['default_distance_unit'] == 'mi' ? 'mi' : 'km',
    unknown: 'km',
  ),
);
