import '../sessions/session.dart' show LastTime;
import 'resistance.dart';

/// An exercise in the library, built-in or custom.
class Exercise {
  Exercise({
    required this.id,
    required this.name,
    required this.custom,
    required this.tracksReps,
    required this.tracksDuration,
    required this.tracksWeight,
    required this.tracksDistance,
    required this.defaultSides,
    required this.equipment,
    required this.muscles,
    this.bandKindId,
    this.bandAssists = false,
    this.instructions,
    this.note,
    this.resistances = const [],
    this.defaultResistance,
    this.linkGroup,
    this.lasts = const {},
    this.versions = const [],
  });

  /// Works for both the list (summary) and detail responses.
  factory Exercise.fromJson(Map<String, dynamic> json) => Exercise(
    id: json['id'] as String,
    name: json['name'] as String,
    custom: json['custom'] as bool,
    tracksReps: json['tracks_reps'] as bool,
    tracksDuration: json['tracks_duration'] as bool,
    tracksWeight: json['tracks_weight'] as bool,
    tracksDistance: json['tracks_distance'] as bool,
    defaultSides: json['default_sides'] as String,
    equipment: json['equipment'] as String?,
    muscles: (json['muscles'] as List).cast<String>(),
    bandKindId: json['band_kind_id'] as String?,
    bandAssists: (json['band_assists'] ?? false) as bool,
    instructions: json['instructions'] as String?,
    note: json['note'] as String?,
    resistances: [...?(json['resistances'] as List?)?.cast<String>()],
    defaultResistance: json['default_resistance'] as String?,
    linkGroup: json['link_group'] as String?,
    lasts: LastTime.mapFromJson(json['lasts']),
    versions: [
      for (final v in json['versions'] as List? ?? const [])
        (
          name: v['name'],
          resistance: v['resistance'],
          instructions: v['instructions'],
        ),
    ],
  );

  final String id;
  final String name;
  final bool custom;
  final bool tracksReps;
  final bool tracksDuration;
  final bool tracksWeight;
  final bool tracksDistance;
  final String defaultSides;
  final String? equipment;
  final List<String> muscles;

  /// Done with a band from this set; you log which colour.
  final String? bandKindId;

  /// The band helps (e.g. assisted pull-ups), so a lighter one is progress.
  final bool bandAssists;
  final String? instructions;
  final String? note;

  /// What it can be done with, and what it usually is; empty with no choice.
  final List<String> resistances;
  final String? defaultResistance;

  /// Shared with the same movement on other equipment, e.g. a barbell.
  final String? linkGroup;

  /// Your most recent set with each resistance; '' without one.
  final Map<String, LastTime> lasts;

  /// How to do it with another resistance, from exercises merged into it.
  final List<({String name, String resistance, String? instructions})> versions;

  /// It starts with a band.
  bool get startsWithBand =>
      resistances.isEmpty ? bandKindId != null : defaultResistance == 'band';

  /// e.g. "Reps · Weight", "Reps · Bodyweight, dumbbell, kettlebell"
  String get metricsLabel => [
    if (tracksReps) 'Reps',
    if (tracksDuration) 'Time',
    if (resistances.isEmpty && tracksWeight) 'Weight',
    if (resistances.isEmpty && bandKindId != null) 'Band',
    if (tracksDistance) 'Distance',
    if (resistances.isNotEmpty)
      [
        resistanceLabel(resistances.first),
        for (final r in resistances.skip(1)) resistanceLabel(r).toLowerCase(),
      ].join(', '),
  ].join(' · ');

  /// What to call for besides [resistances], which say it better.
  String? get otherEquipment => resistances.isEmpty ? equipment : null;
}

String sidesLabel(String sides) => switch (sides) {
  'each_side' => 'Each side',
  'alternating' => 'Alternating',
  _ => 'Both together',
};

/// Where the built-in exercises come from: every exercise you didn't make yourself.
const builtInSource = 'free-exercise-db';
final builtInSourceUrl = Uri.https('github.com', '/yuhonas/free-exercise-db');
