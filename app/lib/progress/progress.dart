/// Progress per exercise: each finished workout's best set, from the API
/// (which works it out from the logged sets).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../editor/draft.dart' show convertWeight, formatLift;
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
    this.estimated1rm,
    this.volume,
  });

  factory ProgressPoint.fromJson(Map<String, dynamic> json) => ProgressPoint(
    sessionId: json['session_id'] as String,
    startedAt: DateTime.parse(json['started_at'] as String),
    value: (json['value'] as num).toDouble(),
    sets: [
      for (final s in (json['sets'] as List? ?? []))
        SetLog.fromJson(s as Map<String, dynamic>),
    ],
    bandId: json['band_id'] as String?,
    reps: json['reps'] as int?,
    durationS: json['duration_s'] as int?,
    estimated1rm: (json['estimated_1rm'] as num?)?.toDouble(),
    volume: (json['volume'] as num?)?.toDouble(),
  );

  /// The same workout, with [value] standing for something else.
  ProgressPoint withValue(double value) => ProgressPoint(
    sessionId: sessionId,
    startedAt: startedAt,
    value: value,
    sets: sets,
    bandId: bandId,
    reps: reps,
    durationS: durationS,
    estimated1rm: estimated1rm,
    volume: volume,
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

  /// Measured by weight: the best set's estimated one-rep max, from sets of
  /// up to 12 reps; and weight × reps over every set.
  final double? estimated1rm;
  final double? volume;
}

/// The heaviest weight lifted for [reps] reps or more: from a logged set
/// ([sessionId]) or one added by hand ([repMaxId]).
class RepMaxRow {
  RepMaxRow({
    required this.reps,
    required this.weight,
    required this.on,
    this.sessionId,
    this.repMaxId,
  });

  factory RepMaxRow.fromJson(Map<String, dynamic> json) => RepMaxRow(
    reps: json['reps'] as int,
    weight: (json['weight'] as num).toDouble(),
    on: json['achieved_on'] != null
        ? DateTime.parse(json['achieved_on'] as String)
        : DateTime.parse(json['started_at'] as String).toLocal(),
    sessionId: json['session_id'] as String?,
    repMaxId: json['rep_max_id'] as String?,
  );

  final int reps;

  /// In the line's weight unit.
  final double weight;

  /// The day it was lifted.
  final DateTime on;
  final String? sessionId;
  final String? repMaxId;

  bool get addedByHand => repMaxId != null;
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
    this.held = false,
    this.lines = const [],
    this.repMaxes = const [],
  });

  factory ExerciseProgress.fromJson(Map<String, dynamic> json) =>
      ExerciseProgress(
        exerciseId: json['exercise_id'] as String,
        name: json['name'] as String,
        measure: json['measure'] as String,
        weightUnit: json['weight_unit'] as String?,
        bandAssists: (json['band_assists'] ?? false) as bool,
        resistance: json['resistance'] as String?,
        held: (json['held'] ?? false) as bool,
        points: [
          for (final p in json['points'] as List)
            ProgressPoint.fromJson(p as Map<String, dynamic>),
        ],
        lines: [
          for (final line in json['lines'] as List? ?? const [])
            ExerciseProgress.fromJson({
              ...line as Map<String, dynamic>,
              'exercise_id': json['exercise_id'],
              'name': json['name'],
            }),
        ],
        repMaxes: [
          for (final r in json['rep_maxes'] as List? ?? const [])
            RepMaxRow.fromJson(r as Map<String, dynamic>),
        ],
      );

  /// This line charting something else per workout, e.g. the estimated 1RM;
  /// workouts without one are left out.
  ExerciseProgress charting(double? Function(ProgressPoint) value) =>
      ExerciseProgress(
        exerciseId: exerciseId,
        name: name,
        measure: measure,
        weightUnit: weightUnit,
        bandAssists: bandAssists,
        resistance: resistance,
        held: held,
        points: [
          for (final p in points)
            if (value(p) case final v?) p.withValue(v),
        ],
      );

  /// One exercise's page, measured by weight: a row per rep count done,
  /// fewest reps first.
  final List<RepMaxRow> repMaxes;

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

  /// Reps with a hold in each, judged by the hold; beside a line of plain
  /// reps when the exercise was done both ways.
  final bool held;

  /// What tells this line from the others: "Kettlebell", "Hold each rep",
  /// "Bodyweight, hold each rep", or plain "Reps" beside a held line.
  String? get lineName {
    final name = resistanceName;
    if (held) return name == null ? 'Hold each rep' : '$name, hold each rep';
    return name ?? (measure == 'reps' ? 'Reps' : null);
  }

  /// A bodyweight lift: its weight is what's added, or below zero, help.
  bool get loaded => resistance == loadedBodyweight;

  /// The lines by chart: weights share one, and each of the others, which
  /// don't compare, has its own.
  List<List<ExerciseProgress>> get charts {
    if (!hasLines) {
      return [
        if (points.isNotEmpty) [this],
      ];
    }
    final weights = [
      for (final l in lines)
        if (l.measure == 'weight' && !l.loaded && l.points.isNotEmpty) l,
    ];
    return [
      if (weights.isNotEmpty) weights,
      for (final l in lines)
        if ((l.measure != 'weight' || l.loaded) && l.points.isNotEmpty) [l],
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

  /// The lines measured by weight, each with its rep-max table.
  List<ExerciseProgress> get weightLines => [
    for (final l in lines.isEmpty ? [this] : lines)
      if (l.measure == 'weight') l,
  ];

  /// The highest estimated 1RM of any workout.
  double? get bestEstimate => points
      .map((p) => p.estimated1rm)
      .nonNulls
      .fold<double?>(null, (a, b) => a == null || b > a ? b : a);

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
    // "10 s × 3": the hold, and how many reps held it.
    if (held && p.reps != null) return '${format(p.value)} × ${p.reps}';
    if (measure != 'band') return format(p.value);
    return [
      bands.label(p.bandId),
      if (p.reps != null) '${p.reps} reps',
      if (p.reps == null && p.durationS != null) '${p.durationS} s',
    ].join(' · ');
  }

  /// e.g. "15 reps", "45 s", "35 lb"
  String format(double value) => switch (measure) {
    'weight' => formatLift(resistance, value, weightUnit ?? 'lb'),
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
  return [
    for (final e in json as List)
      ExerciseProgress.fromJson(e as Map<String, dynamic>),
  ];
});

/// So maxes from workouts are dated by this phone's day, as ones added by
/// hand are.
Map<String, String> _yourDay() => {
  'utc_offset_s': '${DateTime.now().timeZoneOffset.inSeconds}',
};

/// One exercise's progress, with the sets logged each time.
final exerciseProgressProvider =
    FutureProvider.family<ExerciseProgress, String>((ref, exerciseId) async {
      _refreshOnFinishedUploads(ref);
      final json = await ref
          .watch(apiClientProvider)
          .get('/progress/$exerciseId', query: _yourDay());
      return ExerciseProgress.fromJson(json as Map<String, dynamic>);
    });

/// Every lift with a max, the most recently set first.
final repMaxesProvider = FutureProvider<List<ExerciseRepMaxes>>((ref) async {
  _refreshOnFinishedUploads(ref);
  final json = await ref
      .watch(apiClientProvider)
      .get('/rep-maxes', query: _yourDay());
  return [
    for (final e in json as List)
      ExerciseRepMaxes.fromJson(e as Map<String, dynamic>),
  ];
});

/// One lift's rep-max tables, one per thing it's done with.
class ExerciseRepMaxes {
  ExerciseRepMaxes({
    required this.exerciseId,
    required this.name,
    required this.lines,
  });

  factory ExerciseRepMaxes.fromJson(Map<String, dynamic> json) =>
      ExerciseRepMaxes(
        exerciseId: json['exercise_id'] as String,
        name: json['name'] as String,
        lines: [
          for (final l in json['lines'] as List)
            (
              resistance: l['resistance'] as String?,
              weightUnit: l['weight_unit'] as String,
              rows: [
                for (final r in l['rep_maxes'] as List)
                  RepMaxRow.fromJson(r as Map<String, dynamic>),
              ],
            ),
        ],
      );

  final String exerciseId;
  final String name;
  final List<({String? resistance, String weightUnit, List<RepMaxRow> rows})>
  lines;
}

/// Add a max by hand ([id] null) or change one.
Future<void> saveRepMax(
  WidgetRef ref, {
  String? id,
  required String exerciseId,
  String? resistance,
  required int reps,
  required double weight,
  required String weightUnit,
  required DateTime on,
}) async {
  final day =
      '${on.year.toString().padLeft(4, '0')}-'
      '${on.month.toString().padLeft(2, '0')}-${on.day.toString().padLeft(2, '0')}';
  await ref.read(apiClientProvider).put(
    '/rep-maxes/${id ?? const Uuid().v4()}',
    {
      'exercise_id': exerciseId,
      'resistance': resistance,
      'reps': reps,
      'weight': weight,
      'weight_unit': weightUnit,
      'achieved_on': day,
    },
  );
  _maxesChanged(ref, exerciseId);
}

Future<void> deleteRepMax(WidgetRef ref, String id, String exerciseId) async {
  await ref.read(apiClientProvider).delete('/rep-maxes/$id');
  _maxesChanged(ref, exerciseId);
}

void _maxesChanged(WidgetRef ref, String exerciseId) {
  ref.invalidate(exerciseProgressProvider(exerciseId));
  ref.invalidate(repMaxesProvider);
}

/// e.g. "3,240": a large weight, whole, with thousands marked.
String wholeWithCommas(double value) {
  final digits = value.round().abs().toString();
  final grouped = digits.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return value < 0 ? '-$grouped' : grouped;
}
