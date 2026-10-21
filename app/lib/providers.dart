import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/api_client.dart';
import 'models/exercise.dart';
import 'models/workout.dart';
import 'sessions/session_repository.dart';

/// Exercises matching a search ('' = all).
final exercisesProvider = FutureProvider.family<List<Exercise>, String>((
  ref,
  search,
) async {
  final api = ref.watch(apiClientProvider);
  final json = await api.get(
    '/exercises',
    query: search.isEmpty ? null : {'search': search},
  );
  return [for (final e in json as List) Exercise.fromJson(e)];
});

final exerciseProvider = FutureProvider.family<Exercise, String>((
  ref,
  id,
) async {
  final json = await ref.watch(apiClientProvider).get('/exercises/$id');
  return Exercise.fromJson(json);
});

/// Your workouts. With signal, also caches the list and each workout's
/// session template, so they can be shown and started offline later.
final workoutsProvider = FutureProvider<List<WorkoutSummary>>((ref) async {
  final store = ref.watch(localStoreProvider);
  List<dynamic> json;
  try {
    json = await ref.watch(apiClientProvider).get('/workouts') as List;
    await store.saveWorkouts(json);
    unawaited(
      ref.read(sessionRepositoryProvider).cacheTemplates([
        for (final w in json) w['id'] as String,
      ]),
    );
  } on ApiException catch (e) {
    final cached = e.statusCode == 0 ? await store.workouts() : null;
    if (cached == null) rethrow;
    json = cached;
  }
  return [for (final w in json) WorkoutSummary.fromJson(w)];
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
