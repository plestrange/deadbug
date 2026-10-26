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
    this.instructions,
    this.note,
    this.media = const [],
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
    instructions: json['instructions'],
    note: json['note'],
    media: [for (final m in (json['media'] as List?) ?? []) Media.fromJson(m)],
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
  final String? instructions;
  final String? note;

  /// Images, with their credits; only the detail response has them.
  final List<Media> media;

  /// e.g. "Reps · Weight"
  String get metricsLabel => [
    if (tracksReps) 'Reps',
    if (tracksDuration) 'Time',
    if (tracksWeight) 'Weight',
    if (tracksDistance) 'Distance',
  ].join(' · ');
}

String sidesLabel(String sides) => switch (sides) {
  'each_side' => 'Each side',
  'alternating' => 'Alternating',
  _ => 'Both together',
};

/// Who made an image and under what license, as the license asks to be shown.
class Credit {
  Credit({
    required this.credit,
    this.author,
    this.authorUrl,
    this.license,
    this.licenseUrl,
    this.sourceUrl,
    this.derivativeSourceUrl,
  });

  Credit.fromJson(Map<String, dynamic> json)
    : this(
        credit: json['credit'],
        author: json['author'],
        authorUrl: json['author_url'],
        license: json['license'],
        licenseUrl: json['license_url'],
        sourceUrl: json['source_url'],
        derivativeSourceUrl: json['derivative_source_url'],
      );

  /// One line to show with the image, e.g. "Everkinetic · CC-BY-SA 4 · wger".
  final String credit;
  final String? author;
  final String? authorUrl;
  final String? license;
  final String? licenseUrl;

  /// The page the image came from.
  final String? sourceUrl;

  /// The work the image adapts, if any.
  final String? derivativeSourceUrl;
}

/// An image of an exercise, kept in Dead Bug's own storage.
class Media {
  Media({
    required this.id,
    required this.url,
    required this.mine,
    required this.credit,
  });

  factory Media.fromJson(Map<String, dynamic> json) => Media(
    id: json['id'],
    url: json['url'],
    mine: json['mine'],
    credit: Credit.fromJson(json),
  );

  final String id;
  final String url;

  /// You added it, so you can remove it; imported ones stay.
  final bool mine;
  final Credit credit;
}

/// An image from another source you could add to an exercise.
class ImageCandidate {
  ImageCandidate({
    required this.source,
    required this.ref,
    required this.exerciseName,
    required this.thumbnailUrl,
    required this.credit,
  });

  factory ImageCandidate.fromJson(Map<String, dynamic> json) => ImageCandidate(
    source: json['source'],
    ref: json['ref'],
    exerciseName: json['exercise_name'],
    thumbnailUrl: json['thumbnail_url'],
    credit: Credit.fromJson(json),
  );

  final String source;
  final String ref;

  /// The exercise it shows, as the source names it.
  final String exerciseName;
  final String thumbnailUrl;
  final Credit credit;
}
