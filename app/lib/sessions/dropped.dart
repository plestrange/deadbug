import 'session.dart';

/// Changes on this phone that weren't kept, because another device saved the
/// session first and its copy replaced this one (one device at a time). Said
/// on screen and kept in the error log, so they can be entered again by hand.
class Dropped {
  Dropped({
    required this.sessionId,
    required this.name,
    required this.startedAt,
    required this.sets,
  });

  /// [mine] is this phone's copy as it was; [theirs] the server's copy that
  /// replaced it, or null if it was deleted there.
  factory Dropped.between(Session mine, Session? theirs) {
    final kept = {
      for (final b in theirs?.blocks ?? const <SessionBlock>[])
        for (final e in b.exercises)
          for (final s in e.sets) s.id: _values(s),
    };
    return Dropped(
      sessionId: mine.id,
      name: mine.name,
      startedAt: mine.startedAt,
      sets: [
        for (final b in mine.blocks)
          for (final e in b.exercises)
            for (final s in e.sets)
              // Logged here and not there, or changed here.
              if (kept[s.id] != _values(s)) describe(e.exerciseName, s),
      ],
    );
  }

  final String sessionId;
  final String name;
  final DateTime startedAt;

  /// Each set logged or changed here that the other copy doesn't have as it
  /// was here, described in words.
  final List<String> sets;

  /// e.g. "Goblet squat, round 2, left: 10 reps, 25 lb"
  static String describe(String exercise, SetLog s) {
    final where = [
      exercise,
      'round ${s.round}',
      if (s.side != null) s.side!,
    ].join(', ');
    final values = [
      if (s.reps != null) '${s.reps} reps',
      if (s.durationS != null) '${s.durationS} s',
      if (s.weight != null)
        '${_number(s.weight!)} ${s.weightUnit ?? ''}'.trim(),
      if (s.resistance != null) s.resistance!,
    ];
    return values.isEmpty ? where : '$where: ${values.join(', ')}';
  }

  /// For the screen.
  String get message {
    final first = 'Another device saved $name first, so ';
    return switch (sets.length) {
      0 => '${first}the changes made on this phone weren\'t kept.',
      1 =>
        '${first}1 set from this phone wasn\'t kept. It\'s listed in the '
            'Error log.',
      final n =>
        '$first$n sets from this phone weren\'t kept. They\'re listed in '
            'the Error log.',
    };
  }

  /// For the error log: enough to enter the sets again.
  String get logLine {
    final head =
        'Not kept, another device saved first: $name, started '
        '${startedAt.toUtc().toIso8601String()} (session $sessionId)';
    return sets.isEmpty
        ? '$head. No sets were lost; other changes were.'
        : '$head. Sets: ${sets.join('; ')}';
  }

  static String _values(SetLog s) => [
    s.round,
    s.side,
    s.reps,
    s.durationS,
    s.weight,
    s.weight == null ? null : s.weightUnit,
    s.bandId,
    s.resistance,
  ].join('|');

  static String _number(double n) =>
      n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}
