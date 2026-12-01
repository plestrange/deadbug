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
  });

  /// Works for both the list (summary) and detail responses.
  factory Exercise.fromJson(Map<String, dynamic> json) => Exercise(
    id: json['id'],
    name: json['name'],
    custom: json['custom'],
    tracksReps: json['tracks_reps'],
    tracksDuration: json['tracks_duration'],
    tracksWeight: json['tracks_weight'],
    tracksDistance: json['tracks_distance'],
    defaultSides: json['default_sides'],
    equipment: json['equipment'],
    muscles: (json['muscles'] as List).cast<String>(),
    bandKindId: json['band_kind_id'],
    bandAssists: json['band_assists'] ?? false,
    instructions: json['instructions'],
    note: json['note'],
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

  /// e.g. "Reps · Weight"
  String get metricsLabel => [
    if (tracksReps) 'Reps',
    if (tracksDuration) 'Time',
    if (tracksWeight) 'Weight',
    if (bandKindId != null) 'Band',
    if (tracksDistance) 'Distance',
  ].join(' · ');
}

String sidesLabel(String sides) => switch (sides) {
  'each_side' => 'Each side',
  'alternating' => 'Alternating',
  _ => 'Both together',
};

/// Where the built-in exercises come from: every exercise you didn't make yourself.
const builtInSource = 'free-exercise-db';
final builtInSourceUrl = Uri.https('github.com', '/yuhonas/free-exercise-db');
