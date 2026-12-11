/// Editable copies of a workout plan, turned back into the API's save body.
///
/// The editor changes these in place, then sends [WorkoutDraft.toJson] in one
/// PUT /workouts/{id} (or POST /workouts for a new workout). See the API's
/// plans.py for how the server decides which blocks get new versions.
library;

import '../models/resistance.dart';
import '../models/folder.dart';

int _nextKey = 0;

/// A stable identity for list items, so widgets keep their state when reordered.
int newKey() => _nextKey++;

class WorkoutDraft {
  WorkoutDraft({
    this.id,
    this.name = '',
    this.notes,
    this.folder,
    List<PlacementDraft>? placements,
  }) : placements = placements ?? [];

  factory WorkoutDraft.fromJson(Map<String, dynamic> json) => WorkoutDraft(
    id: json['id'],
    name: json['name'],
    notes: json['notes'],
    folder: Folder.maybe(json['folder']),
    placements: [
      for (final p in json['blocks'] as List)
        PlacementDraft.fromJson(p, workoutId: json['id']),
    ],
  );

  /// The version being edited; null for a new workout.
  final String? id;
  String name;
  String? notes;

  /// Where it's listed; null for no folder.
  Folder? folder;
  final List<PlacementDraft> placements;

  Map<String, dynamic> toJson() => {
    'name': name.trim(),
    'notes': (notes?.trim().isEmpty ?? true) ? null : notes!.trim(),
    'folder_id': folder?.id,
    'blocks': [for (final p in placements) p.toJson()],
  };
}

/// A block's place in the workout.
class PlacementDraft {
  PlacementDraft({
    required this.block,
    this.roundsOverride,
    this.restAfterBlockSOverride,
  });

  factory PlacementDraft.fromJson(
    Map<String, dynamic> json, {
    String? workoutId,
  }) => PlacementDraft(
    block: BlockDraft.fromJson(json['block'], workoutId: workoutId),
    roundsOverride: json['rounds_override'],
    restAfterBlockSOverride: json['rest_after_block_s_override'],
  );

  final int key = newKey();
  BlockDraft block;
  int? roundsOverride;
  int? restAfterBlockSOverride;

  Map<String, dynamic> toJson() => {
    'block': block.toJson(),
    'rounds_override': roundsOverride,
    'rest_after_block_s_override': restAfterBlockSOverride,
  };
}

class BlockDraft {
  BlockDraft({
    this.id,
    this.name = '',
    this.flow = 'circuit',
    this.rounds = 1,
    this.otherWorkouts = const [],
    this.folder,
    List<EntryDraft>? entries,
    Map<String, int?>? timerOverrides,
  }) : entries = entries ?? [],
       timerOverrides = timerOverrides ?? {};

  /// From the API. [workoutId] is left out of [otherWorkouts].
  factory BlockDraft.fromJson(Map<String, dynamic> json, {String? workoutId}) =>
      BlockDraft(
        id: json['id'],
        name: json['name'],
        flow: json['flow'],
        rounds: json['rounds'],
        folder: Folder.maybe(json['folder']),
        otherWorkouts: [
          for (final w in json['used_in'] as List)
            if (w['id'] != workoutId) w['name'] as String,
        ],
        entries: [
          for (final e in json['exercises'] as List) EntryDraft.fromJson(e),
        ],
        timerOverrides: {for (final k in blockTimerFields) k: json[k]},
      );

  static const blockTimerFields = [
    'lead_in_s_override',
    'switch_sides_s_override',
    'rest_after_exercise_s_override',
    'rest_between_rounds_s_override',
  ];

  /// The version this was loaded from; null for a new block.
  final String? id;

  /// Save as a new, independent block instead of changing the shared one.
  bool fork = false;
  String name;
  String flow;
  int rounds;

  /// Names of other current workouts that use this block.
  final List<String> otherWorkouts;

  /// Where it's listed; null for no folder. Sent only once [moveTo] changes
  /// it, so saving a workout never moves the blocks in it.
  Folder? folder;
  bool _moved = false;

  void moveTo(Folder? f) {
    folder = f;
    _moved = true;
  }

  final List<EntryDraft> entries;

  /// Kept as loaded; the editor shows only the rests.
  final Map<String, int?> timerOverrides;

  /// Rest after each exercise, before the next one in the round; null uses
  /// your account default.
  int? get restAfterExerciseS =>
      timerOverrides['rest_after_exercise_s_override'];
  set restAfterExerciseS(int? s) =>
      timerOverrides['rest_after_exercise_s_override'] = s;

  /// Rest between rounds (circuit) or sets (straight sets); null uses your
  /// account default.
  int? get restBetweenRoundsS =>
      timerOverrides['rest_between_rounds_s_override'];
  set restBetweenRoundsS(int? s) =>
      timerOverrides['rest_between_rounds_s_override'] = s;

  bool get isShared => id != null && !fork && otherWorkouts.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'fork': fork,
    'name': name.trim(),
    'flow': flow,
    'rounds': rounds,
    ...timerOverrides,
    if (_moved) 'folder_id': folder?.id,
    'exercises': [for (final e in entries) e.toJson()],
  };
}

/// One exercise in a block, with its targets.
class EntryDraft {
  EntryDraft({
    required this.exerciseId,
    required this.exerciseName,
    required this.sides,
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
    this.resistance,
    this.resistances = const [],
    this.notes,
    Map<String, int?>? timerOverrides,
  }) : timerOverrides = timerOverrides ?? {};

  factory EntryDraft.fromJson(Map<String, dynamic> json) => EntryDraft(
    exerciseId: json['exercise_id'],
    exerciseName: json['exercise_name'],
    sides: json['sides'],
    tracksReps: json['tracks_reps'],
    tracksDuration: json['tracks_duration'],
    tracksWeight: json['tracks_weight'],
    tracksDistance: json['tracks_distance'],
    targetReps: json['target_reps'],
    targetRepsMax: json['target_reps_max'],
    targetDurationS: json['target_duration_s'],
    targetWeight: (json['target_weight'] as num?)?.toDouble(),
    targetWeightUnit: json['target_weight_unit'],
    tracksBand: json['tracks_band'] ?? false,
    bandKindId: json['band_kind_id'],
    targetBandId: json['target_band_id'],
    resistance: json['resistance'],
    resistances: [...?(json['resistances'] as List?)?.cast<String>()],
    notes: json['notes'],
    timerOverrides: {for (final k in entryTimerFields) k: json[k]},
  );

  static const entryTimerFields = [
    'lead_in_s_override',
    'switch_sides_s_override',
    'rest_after_exercise_s_override',
  ];

  final int key = newKey();
  final String exerciseId;
  final String exerciseName;
  String sides;
  bool tracksReps;
  bool tracksDuration;
  bool tracksWeight;
  bool tracksDistance;
  int? targetReps;
  int? targetRepsMax;
  int? targetDurationS;

  /// In [targetWeightUnit] ('kg' or 'lb'), as entered. The API stores kg.
  double? targetWeight;
  String? targetWeightUnit;
  bool tracksBand;

  /// The set of bands to choose from. Null if it isn't done with one, or for a
  /// built-in exercise until you pick a set.
  String? bandKindId;
  String? targetBandId;

  /// What the workout starts with, one of [resistances]: it decides whether
  /// there's a weight or a band. Null with no choice.
  String? resistance;
  final List<String> resistances;
  String? notes;
  final Map<String, int?> timerOverrides;

  Map<String, dynamic> toJson() => {
    'exercise_id': exerciseId,
    'tracks_reps': tracksReps,
    'tracks_duration': tracksDuration,
    'tracks_weight': tracksWeight,
    'tracks_distance': tracksDistance,
    'target_reps': targetReps,
    'target_reps_max': targetRepsMax,
    'target_duration_s': targetDurationS,
    'target_weight': targetWeight,
    'target_weight_unit': targetWeight == null ? null : targetWeightUnit,
    'tracks_band': tracksBand && bandKindId != null,
    'target_band_id': tracksBand ? targetBandId : null,
    if (resistances.isNotEmpty) 'resistance': resistance,
    'sides': sides,
    'notes': (notes?.trim().isEmpty ?? true) ? null : notes!.trim(),
    ...timerOverrides,
  };
}

/// 45.0 -> "45", 137.5 -> "137.5"
String formatWeight(double weight, String unit) {
  final text = weight == weight.roundToDouble()
      ? weight.toInt().toString()
      : weight.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  return '$text $unit';
}

/// [weight] as lifted with [resistance]: "35 lb", or for a bodyweight lift
/// "BW + 25 lb", "BW − 40 lb" or just "BW".
String formatLift(String? resistance, double weight, String unit) {
  if (resistance != loadedBodyweight) return formatWeight(weight, unit);
  if (weight == 0) return 'BW';
  final sign = weight < 0 ? '−' : '+';
  return 'BW $sign ${formatWeight(weight.abs(), unit)}'.trim();
}

/// Like [formatLift], shown in [shownIn] when given.
String showLift(
  String? resistance,
  double weight,
  String unit, [
  String? shownIn,
]) => shownIn == null
    ? formatLift(resistance, weight, unit)
    : formatLift(resistance, convertWeight(weight, unit, shownIn), shownIn);

/// Kilograms in a pound: exact, by definition (as in the API's units.py).
const kgPerLb = 0.45359237;

/// [weight] in [from], converted to [to], to 2 decimals like the API.
double convertWeight(double weight, String from, String to) {
  if (from == to) return weight;
  final converted = from == 'lb' ? weight * kgPerLb : weight / kgPerLb;
  return (converted * 100).round() / 100;
}

/// [weight] entered in [unit], shown in [shownIn] when given: 16 kg is
/// "35.27 lb" for someone who uses pounds.
String showWeight(double weight, String unit, [String? shownIn]) =>
    shownIn == null || shownIn == unit
    ? formatWeight(weight, unit)
    : formatWeight(convertWeight(weight, unit, shownIn), shownIn);
