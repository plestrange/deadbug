import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/api_client.dart';
import 'models/exercise.dart';
import 'models/workout.dart';
import 'sessions/session_repository.dart';

/// The copy saved on the phone straight away, if there is one, then [fetch]'s
/// once the API answers. Without signal the saved copy stays.
Stream<T> savedThenFetched<T>(
  Future<T?> saved,
  Future<T> Function() fetch,
) async* {
  final copy = await saved;
  if (copy != null) yield copy;
  try {
    yield await fetch();
  } on ApiException catch (e) {
    if (copy == null || e.statusCode != 0) rethrow;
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
    for (final e in json) Exercise.fromJson(e),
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
  return Exercise.fromJson(json);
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
    for (final w in json) WorkoutSummary.fromJson(w),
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
      if (w['archived_at'] != null) WorkoutSummary.fromJson(w),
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
  return Workout.fromJson(json);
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

const _weightUnitKey = 'weight_unit';

/// The unit you see weights in: your account's choice, remembered on this
/// device so it holds without signal. Pounds until it's known.
final weightUnitProvider = FutureProvider<String>((ref) async {
  final prefs = SharedPreferencesAsync();
  try {
    final me = await ref.watch(meProvider.future);
    final unit = me['default_weight_unit'] as String? ?? 'lb';
    try {
      await prefs.setString(_weightUnitKey, unit);
    } catch (_) {
      // Not remembered; still right while the app is open.
    }
    return unit;
  } catch (_) {
    try {
      return await prefs.getString(_weightUnitKey) ?? 'lb';
    } catch (_) {
      return 'lb';
    }
  }
});

const _distanceUnitKey = 'distance_unit';

/// The unit you see distances in, "mi" or "km": like [weightUnitProvider].
final distanceUnitProvider = FutureProvider<String>((ref) async {
  final prefs = SharedPreferencesAsync();
  try {
    final me = await ref.watch(meProvider.future);
    final unit = me['default_distance_unit'] == 'mi' ? 'mi' : 'km';
    try {
      await prefs.setString(_distanceUnitKey, unit);
    } catch (_) {
      // Not remembered; still right while the app is open.
    }
    return unit;
  } catch (_) {
    try {
      return await prefs.getString(_distanceUnitKey) ?? 'km';
    } catch (_) {
      return 'km';
    }
  }
});
