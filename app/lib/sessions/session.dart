/// A workout as performed, owned by the phone.
///
/// It's started offline from a cached session template (GET
/// /workouts/{id}/session-template) and uploaded whole as the API's
/// SessionIn (PUT /sessions/{id}). The phone generates every ID.
library;

import 'package:uuid/uuid.dart';

import '../models/resistance.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

class Session {
  Session({
    required this.id,
    required this.name,
    required this.status,
    required this.startedAt,
    required this.blocks,
    this.workoutId,
    this.endedAt,
    this.resumeSessionExerciseId,
    this.resumeRound,
    this.resumeSide,
    this.notes,
    this.defaultWeightUnit = 'lb',
    this.defaultLeadInS = 10,
    this.defaultSwitchSidesS = 10,
    this.defaultRestAfterExerciseS = 30,
  });

  /// Copy a template into a new, running session.
  factory Session.start(Map<String, dynamic> template, {DateTime? now}) =>
      Session(
        id: newId(),
        workoutId: template['workout_id'] as String?,
        name: template['name'] as String,
        status: 'in_progress',
        startedAt: (now ?? DateTime.now()).toUtc(),
        defaultWeightUnit: (template['default_weight_unit'] ?? 'lb') as String,
        defaultLeadInS: (template['default_lead_in_s'] ?? 10) as int,
        defaultSwitchSidesS: (template['default_switch_sides_s'] ?? 10) as int,
        defaultRestAfterExerciseS:
            (template['default_rest_after_exercise_s'] ?? 30) as int,
        blocks: [
          for (final b in template['blocks'] as List)
            SessionBlock.fromJson({
              ...b as Map<String, dynamic>,
              'id': newId(),
            }),
        ],
      );

  factory Session.fromJson(Map<String, dynamic> json) => Session(
    id: json['id'] as String,
    workoutId: json['workout_id'] as String?,
    name: json['name'] as String,
    status: json['status'] as String,
    startedAt: DateTime.parse(json['started_at'] as String),
    endedAt: json['ended_at'] == null
        ? null
        : DateTime.parse(json['ended_at'] as String),
    resumeSessionExerciseId: json['resume_session_exercise_id'] as String?,
    resumeRound: json['resume_round'] as int?,
    resumeSide: json['resume_side'] as String?,
    notes: json['notes'] as String?,
    defaultWeightUnit: (json['default_weight_unit'] ?? 'lb') as String,
    defaultLeadInS: (json['default_lead_in_s'] ?? 10) as int,
    defaultSwitchSidesS: (json['default_switch_sides_s'] ?? 10) as int,
    defaultRestAfterExerciseS:
        (json['default_rest_after_exercise_s'] ?? 30) as int,
    blocks: [
      for (final b in json['blocks'] as List)
        SessionBlock.fromJson(b as Map<String, dynamic>),
    ],
  );

  final String id;
  final String? workoutId;
  String name;

  /// in_progress, paused, completed or abandoned.
  String status;
  DateTime startedAt;
  DateTime? endedAt;
  String? resumeSessionExerciseId;
  int? resumeRound;
  String? resumeSide;
  String? notes;

  /// For weights with no history; phone-only (the API ignores it).
  final String defaultWeightUnit;

  /// Your account's timer settings when the workout started, for an exercise
  /// added during it; phone-only. Sessions saved before they were kept get
  /// the account's starting defaults.
  final int defaultLeadInS;
  final int defaultSwitchSidesS;
  final int defaultRestAfterExerciseS;
  final List<SessionBlock> blocks;

  /// The server's revision of this copy, when it was fetched straight from
  /// the server to show or edit; null for this phone's own copy. Not saved
  /// with it, since this phone's copy can be older or newer than the server's.
  int? serverRevision;

  bool get isRunning => status == 'in_progress';

  /// When something was last logged, else when it started.
  DateTime get lastActive => [
    startedAt,
    for (final b in blocks)
      for (final e in b.exercises)
        for (final s in e.sets) s.completedAt,
  ].reduce((a, b) => a.isAfter(b) ? a : b);
  bool get isUnfinished => status == 'in_progress' || status == 'paused';

  /// The API's SessionIn, plus the id so a stored copy is self-contained.
  Map<String, dynamic> toJson() => {
    'id': id,
    'workout_id': workoutId,
    'name': name,
    'status': status,
    'started_at': startedAt.toUtc().toIso8601String(),
    'ended_at': endedAt?.toUtc().toIso8601String(),
    'resume_session_exercise_id': resumeSessionExerciseId,
    'resume_round': resumeRound,
    'resume_side': resumeSide,
    'notes': notes,
    'default_weight_unit': defaultWeightUnit,
    'default_lead_in_s': defaultLeadInS,
    'default_switch_sides_s': defaultSwitchSidesS,
    'default_rest_after_exercise_s': defaultRestAfterExerciseS,
    'blocks': [for (final b in blocks) b.toJson()],
  };
}

class SessionBlock {
  SessionBlock({
    required this.id,
    required this.position,
    required this.name,
    required this.flow,
    required this.rounds,
    required this.restBetweenRoundsS,
    required this.restAfterBlockS,
    required this.exercises,
    this.sourceBlockId,
  });

  /// From a stored session, or from a template block (given a new id).
  factory SessionBlock.fromJson(Map<String, dynamic> json) => SessionBlock(
    id: json['id'] as String,
    sourceBlockId: json['source_block_id'] as String?,
    position: json['position'] as int,
    name: json['name'] as String,
    flow: json['flow'] as String,
    rounds: json['rounds'] as int,
    restBetweenRoundsS: json['rest_between_rounds_s'] as int,
    restAfterBlockS: json['rest_after_block_s'] as int,
    exercises: [
      for (final e in json['exercises'] as List)
        SessionExercise.fromJson({'id': newId(), ...e as Map<String, dynamic>}),
    ],
  );

  final String id;
  final String? sourceBlockId;
  int position;
  String name;
  String flow;
  int rounds;
  int restBetweenRoundsS;
  int restAfterBlockS;
  final List<SessionExercise> exercises;

  Map<String, dynamic> toJson() => {
    'id': id,
    'source_block_id': sourceBlockId,
    'position': position,
    'name': name,
    'flow': flow,
    'rounds': rounds,
    'rest_between_rounds_s': restBetweenRoundsS,
    'rest_after_block_s': restAfterBlockS,
    'exercises': [for (final e in exercises) e.toJson()],
  };
}

class SessionExercise {
  SessionExercise({
    required this.id,
    required this.exerciseId,
    required this.exerciseName,
    required this.position,
    required this.sides,
    required this.leadInS,
    required this.switchSidesS,
    required this.restAfterExerciseS,
    this.sourceBlockExerciseId,
    this.tracksReps = true,
    this.tracksDuration = false,
    this.tracksWeight = false,
    this.tracksDistance = false,
    this.targetReps,
    this.targetRepsMax,
    this.targetDurationS,
    this.targetWeight,
    this.targetWeightUnit,
    this.tracksBand = false,
    this.bandKindId,
    this.targetBandId,
    this.notes,
    this.status = 'pending',
    this.replacesSessionExerciseId,
    this.firstRound = 1,
    this.resistance,
    String? plannedResistance,
    this.resistances = const [],
    this.lasts = const {},
    this._last,
    List<SetLog>? sets,
  }) : plannedResistance = plannedResistance ?? resistance,
       sets = sets ?? [];

  /// A stored exercise keeps its id; a template exercise is given one.
  factory SessionExercise.fromJson(Map<String, dynamic> json) =>
      SessionExercise(
        id: json['id'] as String,
        exerciseId: json['exercise_id'] as String,
        exerciseName: json['exercise_name'] as String,
        sourceBlockExerciseId: json['source_block_exercise_id'] as String?,
        position: json['position'] as int,
        tracksReps: json['tracks_reps'] as bool,
        tracksDuration: json['tracks_duration'] as bool,
        tracksWeight: json['tracks_weight'] as bool,
        tracksDistance: json['tracks_distance'] as bool,
        targetReps: json['target_reps'] as int?,
        targetRepsMax: json['target_reps_max'] as int?,
        targetDurationS: json['target_duration_s'] as int?,
        targetWeight: (json['target_weight'] as num?)?.toDouble(),
        targetWeightUnit: json['target_weight_unit'] as String?,
        tracksBand: (json['tracks_band'] ?? false) as bool,
        bandKindId: json['band_kind_id'] as String?,
        targetBandId: json['target_band_id'] as String?,
        sides: json['sides'] as String,
        leadInS: json['lead_in_s'] as int,
        switchSidesS: json['switch_sides_s'] as int,
        restAfterExerciseS: json['rest_after_exercise_s'] as int,
        notes: json['notes'] as String?,
        status: (json['status'] ?? 'pending') as String,
        replacesSessionExerciseId:
            json['replaces_session_exercise_id'] as String?,
        firstRound: (json['first_round'] ?? 1) as int,
        resistance: json['resistance'] as String?,
        plannedResistance: json['planned_resistance'] as String?,
        resistances: [...?(json['resistances'] as List?)?.cast<String>()],
        lasts: LastTime.mapFromJson(json['lasts']),
        last: json['last'] == null
            ? null
            : LastTime.fromJson(json['last'] as Map<String, dynamic>),
        sets: [
          for (final s in (json['sets'] as List?) ?? [])
            SetLog.fromJson(s as Map<String, dynamic>),
        ],
      );

  final String id;
  final String exerciseId;
  final String exerciseName;
  final String? sourceBlockExerciseId;
  int position;
  bool tracksReps;
  bool tracksDuration;
  bool tracksWeight;
  bool tracksDistance;
  int? targetReps;
  int? targetRepsMax;
  int? targetDurationS;
  double? targetWeight;
  String? targetWeightUnit;

  /// Done with a band from the set [bandKindId]; [targetBandId] is the
  /// workout's.
  bool tracksBand;
  String? bandKindId;
  String? targetBandId;

  /// both_together, each_side or alternating.
  String sides;
  int leadInS;
  int switchSidesS;
  int restAfterExerciseS;
  String? notes;

  /// pending, done, skipped or swapped_out.
  String status;
  String? replacesSessionExerciseId;

  /// Added partway through a circuit: it joins from this round on.
  int firstRound;

  /// What it's being done with now, one of [resistances]; null for an
  /// exercise with no choice.
  String? resistance;

  /// What it started with: the workout's, which its target weight is for.
  final String? plannedResistance;
  final List<String> resistances;

  /// Your most recent set with each resistance before this session.
  final Map<String, LastTime> lasts;
  final LastTime? _last;
  final List<SetLog> sets;

  /// Your most recent set of this exercise before this session, if any: with
  /// the resistance in use.
  LastTime? get last => resistance == null
      ? _last
      : lasts[resistance] ?? (resistance == plannedResistance ? _last : null);

  /// The target weight, unless you've switched to something else.
  double? get weightTarget =>
      resistance == plannedResistance ? targetWeight : null;

  /// Where its weight starts with nothing to go by: a bodyweight lift has
  /// none added.
  double? get noWeight => resistance == loadedBodyweight ? 0 : null;

  /// Do it with [resistance] from now on. [bandKindId] is the set of bands to
  /// use, if that's a band and the exercise has none of its own.
  void switchTo(String resistance, {String? bandKindId}) {
    this.resistance = resistance;
    tracksWeight = isWeighted(resistance);
    tracksBand = resistance == 'band';
    this.bandKindId ??= bandKindId;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'exercise_id': exerciseId,
    // Not part of the API's input (it ignores it); kept so a stored session can
    // be shown offline.
    'exercise_name': exerciseName,
    'source_block_exercise_id': sourceBlockExerciseId,
    'position': position,
    'tracks_reps': tracksReps,
    'tracks_duration': tracksDuration,
    'tracks_weight': tracksWeight,
    'tracks_distance': tracksDistance,
    'target_reps': targetReps,
    'target_reps_max': targetRepsMax,
    'target_duration_s': targetDurationS,
    'target_weight': targetWeight,
    'target_weight_unit': targetWeight == null ? null : targetWeightUnit,
    'tracks_band': tracksBand,
    'band_kind_id': bandKindId,
    'target_band_id': targetBandId,
    'sides': sides,
    'lead_in_s': leadInS,
    'switch_sides_s': switchSidesS,
    'rest_after_exercise_s': restAfterExerciseS,
    'notes': notes,
    'status': status,
    'replaces_session_exercise_id': replacesSessionExerciseId,
    'first_round': firstRound,
    'resistance': resistance,
    // Phone-only from here to the sets.
    'planned_resistance': plannedResistance,
    'resistances': resistances,
    'lasts': {
      for (final MapEntry(:key, :value) in lasts.entries) key: value.toJson(),
    },
    'last': _last?.toJson(),
    'sets': [for (final s in sets) s.toJson()],
  };
}

/// One completed piece of work: a round of reps, or one side of a hold.
class SetLog {
  SetLog({
    required this.id,
    required this.round,
    required this.completedAt,
    this.side,
    this.reps,
    this.durationS,
    this.weight,
    this.weightUnit,
    this.bandId,
    this.resistance,
  });

  factory SetLog.fromJson(Map<String, dynamic> json) => SetLog(
    id: json['id'] as String,
    round: json['round'] as int,
    side: json['side'] as String?,
    reps: json['reps'] as int?,
    durationS: json['duration_s'] as int?,
    weight: (json['weight'] as num?)?.toDouble(),
    weightUnit: json['weight_unit'] as String?,
    bandId: json['band_id'] as String?,
    resistance: json['resistance'] as String?,
    completedAt: DateTime.parse(json['completed_at'] as String),
  );

  final String id;
  int round;

  /// left or right for each_side exercises; null otherwise.
  String? side;
  int? reps;
  int? durationS;

  /// In [weightUnit], as entered. The API also stores kg.
  double? weight;
  String? weightUnit;
  String? bandId;

  /// What it was done with, for an exercise with a choice.
  String? resistance;
  DateTime completedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'round': round,
    'side': side,
    'reps': reps,
    'duration_s': durationS,
    'weight': weight,
    'weight_unit': weight == null ? null : weightUnit,
    'band_id': bandId,
    'resistance': resistance,
    'completed_at': completedAt.toUtc().toIso8601String(),
  };
}

/// Your most recent set of an exercise from earlier sessions, for pre-filling.
class LastTime {
  LastTime({
    this.reps,
    this.durationS,
    this.weight,
    this.weightUnit,
    this.bandId,
  });

  factory LastTime.fromJson(Map<String, dynamic> json) => LastTime(
    reps: json['reps'] as int?,
    durationS: json['duration_s'] as int?,
    weight: (json['weight'] as num?)?.toDouble(),
    weightUnit: json['weight_unit'] as String?,
    bandId: json['band_id'] as String?,
  );

  /// The API's `lasts`: by resistance, "" without one.
  static Map<String, LastTime> mapFromJson(dynamic json) => {
    for (final MapEntry(:key, :value)
        in (json as Map<String, dynamic>? ?? const {}).entries)
      key: LastTime.fromJson(value as Map<String, dynamic>),
  };

  final int? reps;
  final int? durationS;
  final double? weight;
  final String? weightUnit;
  final String? bandId;

  Map<String, dynamic> toJson() => {
    'reps': reps,
    'duration_s': durationS,
    'weight': weight,
    'weight_unit': weightUnit,
    'band_id': bandId,
  };
}
