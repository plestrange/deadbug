import '../editor/draft.dart' show showWeight;

/// A workout plan version, with its blocks and exercises.
class WorkoutSummary {
  WorkoutSummary({required this.id, required this.name, this.notes});

  factory WorkoutSummary.fromJson(Map<String, dynamic> json) =>
      WorkoutSummary(id: json['id'], name: json['name'], notes: json['notes']);

  final String id;
  final String name;
  final String? notes;
}

class Workout {
  Workout({
    required this.id,
    required this.name,
    required this.isCurrent,
    required this.placements,
    this.notes,
    this.archivedAt,
  });

  factory Workout.fromJson(Map<String, dynamic> json) => Workout(
    id: json['id'],
    name: json['name'],
    notes: json['notes'],
    isCurrent: json['is_current'],
    archivedAt: json['archived_at'] == null
        ? null
        : DateTime.parse(json['archived_at']),
    placements: [for (final p in json['blocks'] as List) Placement.fromJson(p)],
  );

  final String id;
  final String name;
  final String? notes;
  final bool isCurrent;
  final List<Placement> placements;

  /// Set when it's archived: kept, but out of the Workouts list.
  final DateTime? archivedAt;
}

/// A block's place in a workout, with the settings that belong to this workout.
class Placement {
  Placement({required this.block, this.roundsOverride});

  factory Placement.fromJson(Map<String, dynamic> json) => Placement(
    block: Block.fromJson(json['block']),
    roundsOverride: json['rounds_override'],
  );

  final Block block;
  final int? roundsOverride;

  int get rounds => roundsOverride ?? block.rounds;
}

class Block {
  Block({
    required this.id,
    required this.name,
    required this.flow,
    required this.rounds,
    required this.usedIn,
    required this.exercises,
  });

  factory Block.fromJson(Map<String, dynamic> json) => Block(
    id: json['id'],
    name: json['name'],
    flow: json['flow'],
    rounds: json['rounds'],
    usedIn: [for (final w in json['used_in'] as List) w['name'] as String],
    exercises: [
      for (final e in json['exercises'] as List) BlockExercise.fromJson(e),
    ],
  );

  final String id;
  final String name;
  final String flow;
  final int rounds;
  final List<String> usedIn;
  final List<BlockExercise> exercises;

  String get flowLabel => flow == 'circuit' ? 'Circuit' : 'Straight sets';
}

class BlockExercise {
  BlockExercise({
    required this.exerciseId,
    required this.exerciseName,
    required this.sides,
    this.targetReps,
    this.targetRepsMax,
    this.targetDurationS,
    this.targetWeight,
    this.targetWeightUnit,
    this.notes,
  });

  factory BlockExercise.fromJson(Map<String, dynamic> json) => BlockExercise(
    exerciseId: json['exercise_id'],
    exerciseName: json['exercise_name'],
    sides: json['sides'],
    targetReps: json['target_reps'],
    targetRepsMax: json['target_reps_max'],
    targetDurationS: json['target_duration_s'],
    targetWeight: (json['target_weight'] as num?)?.toDouble(),
    targetWeightUnit: json['target_weight_unit'],
    notes: json['notes'],
  );

  final String exerciseId;
  final String exerciseName;
  final String sides;
  final int? targetReps;
  final int? targetRepsMax;
  final int? targetDurationS;
  final double? targetWeight;
  final String? targetWeightUnit;
  final String? notes;

  /// e.g. "10–15 reps", "30 s", "8 reps · 20 s"
  String get targetLabel => targetLabelIn(null);

  /// The target with its weight shown in [unit], when given.
  String targetLabelIn(String? unit) {
    final parts = [
      if (targetReps != null)
        targetRepsMax != null
            ? '$targetReps–$targetRepsMax reps'
            : '$targetReps reps',
      if (targetDurationS != null) '$targetDurationS s',
      if (targetWeight != null)
        showWeight(targetWeight!, targetWeightUnit!, unit),
    ];
    return parts.isEmpty ? 'No target' : parts.join(' · ');
  }
}
