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
    this.back = const [],
  });

  /// [mine] is this phone's copy as it was; [theirs] the server's copy that
  /// replaced it, or null if it was deleted there.
  factory Dropped.between(Session mine, Session? theirs) {
    Map<String, (String, SetLog)> sets(Session? s) => {
      for (final b in s?.blocks ?? const <SessionBlock>[])
        for (final e in b.exercises)
          for (final set in e.sets) set.id: (e.exerciseName, set),
    };
    final here = sets(mine);
    final there = sets(theirs);
    return Dropped(
      sessionId: mine.id,
      name: mine.name,
      startedAt: mine.startedAt,
      sets: [
        // Logged here and not there, or changed here.
        for (final MapEntry(key: id, value: (name, set)) in here.entries)
          if (there[id] == null || _values(there[id]!.$2) != _values(set))
            describe(name, set),
      ],
      back: [
        // Deleted here, still there.
        for (final MapEntry(key: id, value: (name, set)) in there.entries)
          if (!here.containsKey(id)) describe(name, set),
      ],
    );
  }

  final String sessionId;
  final String name;
  final DateTime startedAt;

  /// Each set logged or changed here that the other copy doesn't have as it
  /// was here, described in words.
  final List<String> sets;

  /// Each set deleted here that the other copy still has, so it's back.
  final List<String> back;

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
    final what = [
      if (sets.length == 1) '1 set from this phone wasn\'t kept',
      if (sets.length > 1) '${sets.length} sets from this phone weren\'t kept',
      if (back.length == 1) '1 set deleted on this phone is back',
      if (back.length > 1) '${back.length} sets deleted on this phone are back',
    ];
    final first = 'Another device saved $name first, so ';
    return what.isEmpty
        ? '${first}the changes made on this phone weren\'t kept.'
        : '$first${what.join(' and ')}. Details are in the Error log.';
  }

  /// For the error log: enough to enter the sets again.
  String get logLine {
    final head =
        'Not kept, another device saved first: $name, started '
        '${startedAt.toUtc().toIso8601String()} (session $sessionId)';
    if (sets.isEmpty && back.isEmpty) {
      return '$head. No sets were lost; other changes were.';
    }
    return [
      head,
      if (sets.isNotEmpty) 'Not kept: ${sets.join('; ')}',
      if (back.isNotEmpty) 'Deleted here, back: ${back.join('; ')}',
    ].join('. ');
  }

  /// What the phone logged. Not the resistance: the server works that out
  /// again when it sends a set back (from the exercise, when the set has
  /// none), so it can differ without anything having changed here.
  static String _values(SetLog s) => [
    s.round,
    s.side,
    s.reps,
    s.durationS,
    s.weight,
    s.weight == null ? null : s.weightUnit,
    s.bandId,
  ].join('|');

  static String _number(double n) =>
      n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}
