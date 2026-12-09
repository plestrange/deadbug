/// Progress per exercise: each finished workout's best set, from the API
/// (which works it out from the logged sets).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../editor/draft.dart' show convertWeight, formatWeight;
import '../models/resistance.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';

/// One workout's best set of an exercise.
class ProgressPoint {
  ProgressPoint({
    required this.sessionId,
    required this.startedAt,
    required this.value,
    this.sets = const [],
    this.bandId,
    this.reps,
    this.durationS,
  });

  factory ProgressPoint.fromJson(Map<String, dynamic> json) => ProgressPoint(
    sessionId: json['session_id'],
    startedAt: DateTime.parse(json['started_at']),
    value: (json['value'] as num).toDouble(),
    sets: [for (final s in (json['sets'] as List? ?? [])) SetLog.fromJson(s)],
    bandId: json['band_id'],
    reps: json['reps'],
    durationS: json['duration_s'],
  );

  final String sessionId;
  final DateTime startedAt;

  /// By the exercise's measure: weight, seconds or reps; for a band, its
  /// place in its set (1 = lightest).
  final double value;

  /// Measured by band: the best set's band, and its reps or hold.
  final String? bandId;
  final int? reps;
  final int? durationS;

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
    this.bandAssists = false,
    this.resistance,
    this.lines = const [],
  });

  factory ExerciseProgress.fromJson(Map<String, dynamic> json) =>
      ExerciseProgress(
        exerciseId: json['exercise_id'],
        name: json['name'],
        measure: json['measure'],
        weightUnit: json['weight_unit'],
        bandAssists: json['band_assists'] ?? false,
        resistance: json['resistance'],
        points: [
          for (final p in json['points'] as List) ProgressPoint.fromJson(p),
        ],
        lines: [
          for (final line in json['lines'] as List? ?? const [])
            ExerciseProgress.fromJson({
              ...line,
              'exercise_id': json['exercise_id'],
              'name': json['name'],
            }),
        ],
      );

  final String exerciseId;
  final String name;

  /// What this is the progress with, for an exercise with a choice.
  final String? resistance;

  /// One for each resistance you've used, most recent first. The rest of this
  /// object repeats the first.
  final List<ExerciseProgress> lines;

  /// More than one to tell apart.
  bool get hasLines => lines.length > 1;

  String? get resistanceName =>
      resistance == null ? null : resistanceLabel(resistance!);

  /// The lines by chart: weights share one, and each of the others, which
  /// don't compare, has its own.
  List<List<ExerciseProgress>> get charts {
    if (!hasLines) {
      return [
        [this],
      ];
    }
    final weights = [
      for (final l in lines)
        if (l.measure == 'weight') l,
    ];
    return [
      if (weights.isNotEmpty) weights,
      for (final l in lines)
        if (l.measure != 'weight') [l],
    ];
  }

  /// A weight's [value] in [unit], to share a chart.
  double valueIn(String? unit, double value) =>
      measure != 'weight' || unit == null || weightUnit == null
      ? value
      : convertWeight(value, weightUnit!, unit);

  /// Every workout with every set, whatever it was done with. Oldest first.
  List<({String sessionId, DateTime startedAt, List<SetLog> sets})>
  get workouts {
    final byId =
        <String, ({String sessionId, DateTime startedAt, List<SetLog> sets})>{};
    for (final p in hasLines ? lines.expand((l) => l.points) : points) {
      byId
          .putIfAbsent(
            p.sessionId,
            () => (sessionId: p.sessionId, startedAt: p.startedAt, sets: []),
          )
          .sets
          .addAll(p.sets);
    }
    for (final w in byId.values) {
      w.sets.sort((a, b) => a.completedAt.compareTo(b.completedAt));
    }
    return byId.values.toList()
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  }

  String bestLabel(Bands bands) => show(bestPoint, bands);

  /// weight (heaviest), band (heaviest, then most reps), duration (longest
  /// hold) or reps (most in a set).
  final String measure;

  /// Measured by band: the band helps, so a lighter one is better.
  final bool bandAssists;

  /// For weights: the unit the latest weighted set was entered in.
  final String? weightUnit;

  /// Oldest first.
  final List<ProgressPoint> points;

  /// How good a workout's best set was: by band, the band first (the
  /// lighter, if it assists), then reps or hold on it.
  int _compare(ProgressPoint a, ProgressPoint b) {
    if (measure != 'band') return a.value.compareTo(b.value);
    final band = bandAssists
        ? b.value.compareTo(a.value)
        : a.value.compareTo(b.value);
    if (band != 0) return band;
    return (a.reps ?? a.durationS ?? 0).compareTo(b.reps ?? b.durationS ?? 0);
  }

  ProgressPoint get bestPoint =>
      points.reduce((a, b) => _compare(b, a) > 0 ? b : a);

  double get best => bestPoint.value;

  /// The latest workout against the one before.
  Trend get trend {
    if (points.length < 2) return Trend.flat;
    final [..., before, last] = points;
    final c = _compare(last, before);
    return c > 0 ? Trend.up : (c < 0 ? Trend.down : Trend.flat);
  }

  /// A workout's best set: e.g. "35 lb", or by band "Green · 15 reps".
  String show(ProgressPoint p, Bands bands) {
    if (measure != 'band') return format(p.value);
    return [
      bands.label(p.bandId),
      if (p.reps != null) '${p.reps} reps',
      if (p.reps == null && p.durationS != null) '${p.durationS} s',
    ].join(' · ');
  }

  /// e.g. "15 reps", "45 s", "35 lb"
  String format(double value) => switch (measure) {
    'weight' => formatWeight(value, weightUnit ?? 'lb'),
    'duration' => '${value.round()} s',
    _ => '${value.round()} reps',
  };

  /// What the chart's numbers are in.
  String get unitLabel => switch (measure) {
    'weight' => weightUnit ?? 'lb',
    'band' => bandAssists ? 'band, lighter is better' : 'band',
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
