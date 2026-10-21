/// Progress per exercise: each finished workout's best set, from the API
/// (which works it out from the logged sets).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../editor/draft.dart' show formatWeight;
import '../sessions/session.dart';
import '../sessions/session_repository.dart';

/// One workout's best set of an exercise.
class ProgressPoint {
  ProgressPoint({
    required this.sessionId,
    required this.startedAt,
    required this.value,
    this.sets = const [],
  });

  factory ProgressPoint.fromJson(Map<String, dynamic> json) => ProgressPoint(
    sessionId: json['session_id'],
    startedAt: DateTime.parse(json['started_at']),
    value: (json['value'] as num).toDouble(),
    sets: [for (final s in (json['sets'] as List? ?? [])) SetLog.fromJson(s)],
  );

  final String sessionId;
  final DateTime startedAt;

  /// By the exercise's measure: weight, seconds or reps.
  final double value;

  /// Every set logged that workout; only for one exercise's progress.
  final List<SetLog> sets;
}

enum Trend { up, down, flat }

class ExerciseProgress {
  ExerciseProgress({
    required this.exerciseId,
    required this.name,
    required this.measure,
    required this.points,
    this.weightUnit,
  });

  factory ExerciseProgress.fromJson(Map<String, dynamic> json) =>
      ExerciseProgress(
        exerciseId: json['exercise_id'],
        name: json['name'],
        measure: json['measure'],
        weightUnit: json['weight_unit'],
        points: [
          for (final p in json['points'] as List) ProgressPoint.fromJson(p),
        ],
      );

  final String exerciseId;
  final String name;

  /// weight (heaviest), duration (longest hold) or reps (most in a set).
  final String measure;

  /// For weights: the unit the latest weighted set was entered in.
  final String? weightUnit;

  /// Oldest first.
  final List<ProgressPoint> points;

  double get best => points.map((p) => p.value).reduce((a, b) => a > b ? a : b);

  /// The latest workout against the one before.
  Trend get trend {
    if (points.length < 2) return Trend.flat;
    final [..., before, last] = points;
    if (last.value > before.value) return Trend.up;
    return last.value < before.value ? Trend.down : Trend.flat;
  }

  /// e.g. "15 reps", "45 s", "35 lb"
  String format(double value) => switch (measure) {
    'weight' => formatWeight(value, weightUnit ?? 'kg'),
    'duration' => '${value.round()} s',
    _ => '${value.round()} reps',
  };

  /// What the chart's numbers are in.
  String get unitLabel => switch (measure) {
    'weight' => weightUnit ?? 'kg',
    'duration' => 'seconds',
    _ => 'reps',
  };
}

/// Refetch after a finished workout uploads (finishing, logging a past one or
/// editing one), since that's when the server's numbers change.
void _refreshOnFinishedUploads(Ref ref) {
  final repo = ref.watch(sessionRepositoryProvider);
  final uploads = repo.uploaded.listen((id) async {
    final session = await repo.session(id);
    if (session == null ||
        !const {'in_progress', 'paused'}.contains(session.status)) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(uploads.cancel);
}

/// Every exercise you've logged, most recently done first.
final progressProvider = FutureProvider<List<ExerciseProgress>>((ref) async {
  _refreshOnFinishedUploads(ref);
  final json = await ref.watch(apiClientProvider).get('/progress');
  return [for (final e in json as List) ExerciseProgress.fromJson(e)];
});

/// One exercise's progress, with the sets logged each time.
final exerciseProgressProvider =
    FutureProvider.family<ExerciseProgress, String>((ref, exerciseId) async {
      _refreshOnFinishedUploads(ref);
      final json = await ref
          .watch(apiClientProvider)
          .get('/progress/$exerciseId');
      return ExerciseProgress.fromJson(json);
    });
