/// Finished workouts, for the History tab: the API's list plus any on this
/// phone that haven't uploaded yet.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../activities/activity.dart';
import '../api/api_client.dart';
import '../bands/bands.dart';
import '../editor/draft.dart';
import '../sessions/flow.dart' show SessionFlow;
import '../sessions/session.dart';
import '../sessions/session_repository.dart';

/// One finished session, as listed in History (the API's SessionSummary).
class SessionSummary {
  SessionSummary({
    required this.id,
    required this.name,
    required this.status,
    required this.startedAt,
    required this.exerciseCount,
    required this.exercisesDone,
    required this.roundsPlanned,
    required this.roundsDone,
    this.workoutId,
    this.endedAt,
    this.cardio = false,
    this.pendingUpload = false,
  });

  factory SessionSummary.fromJson(Map<String, dynamic> json) => SessionSummary(
    id: json['id'],
    workoutId: json['workout_id'],
    name: json['name'],
    status: json['status'],
    startedAt: DateTime.parse(json['started_at']),
    endedAt: json['ended_at'] == null ? null : DateTime.parse(json['ended_at']),
    exerciseCount: json['exercise_count'],
    exercisesDone: json['exercises_done'],
    // Before the API sent these, whole exercises were all there was.
    roundsPlanned: json['rounds_planned'] ?? json['exercise_count'],
    roundsDone: json['rounds_done'] ?? json['exercises_done'],
    cardio: json['cardio'] ?? false,
  );

  /// Counted the same way as the API.
  factory SessionSummary.fromSession(
    Session session, {
    required bool pendingUpload,
  }) {
    final exercises = [
      for (final b in session.blocks)
        for (final e in b.exercises)
          if (e.status != 'swapped_out') e,
    ];
    final rounds = session.roundsProgress;
    return SessionSummary(
      id: session.id,
      workoutId: session.workoutId,
      name: session.name,
      status: session.status,
      startedAt: session.startedAt,
      endedAt: session.endedAt,
      exerciseCount: exercises.length,
      exercisesDone: exercises.where((e) => e.status == 'done').length,
      roundsPlanned: rounds.planned,
      roundsDone: rounds.done,
      cardio: exercises.any((e) => e.tracksDistance),
      pendingUpload: pendingUpload,
    );
  }

  final String id;
  final String? workoutId;
  final String name;
  final String status;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Not counting swapped-out exercises.
  final int exerciseCount;
  final int exercisesDone;

  /// Each exercise once per round, skipped ones included, and how many of
  /// those had every side logged: how much of the workout was done.
  final int roundsPlanned;
  final int roundsDone;

  /// From 0 to 1; a workout with nothing planned counts as done.
  double get fractionDone =>
      roundsPlanned == 0 ? 1 : (roundsDone / roundsPlanned).clamp(0, 1);

  bool get finishedAll => roundsDone >= roundsPlanned;

  /// An exercise tracks distance (running, biking): only then is the time
  /// worth showing.
  final bool cardio;

  /// Saved on this phone but not uploaded yet.
  final bool pendingUpload;

  Duration? get duration => endedAt?.difference(startedAt);

  /// e.g. "9 exercises", "9 exercises · 63% done", "32 min · 1 exercise"
  String get detailLabel => [
    if (duration case final d? when cardio && d.inMinutes > 0)
      '${d.inMinutes} min',
    exerciseCount == 1 ? '1 exercise' : '$exerciseCount exercises',
    if (!finishedAll) '${(fractionDone * 100).floor()}% done',
  ].join(' · ');
}

class History {
  History(this.sessions, {this.activities = const [], this.offline = false});

  /// Newest first.
  final List<SessionSummary> sessions;

  /// Runs and rides imported from Health Connect, newest first.
  final List<ActivitySummary> activities;

  /// No signal: only the sessions saved on this phone are listed.
  final bool offline;
}

/// The phone's copy wins while it's waiting to upload, since it's newer.
Future<History> loadHistory(ApiClient api, SessionRepository repo) async {
  final pending = await repo.pending();
  final local = await repo.finished();
  final byId = <String, SessionSummary>{};
  final activities = <ActivitySummary>[];
  var offline = false;
  try {
    final sessions = await api.get(
      '/sessions',
      query: {'finished': 'true', 'limit': '500'},
    );
    for (final s in sessions as List) {
      byId[s['id']] = SessionSummary.fromJson(s);
    }
    final imported = await api.get('/activities', query: {'limit': '1000'});
    activities.addAll([
      for (final a in imported as List) ActivitySummary.fromJson(a),
    ]);
  } on ApiException catch (e) {
    if (e.statusCode != 0) rethrow;
    offline = true;
  }
  for (final session in local) {
    final waiting = pending.containsKey(session.id);
    if (waiting || offline) {
      byId[session.id] = SessionSummary.fromSession(
        session,
        pendingUpload: waiting,
      );
    }
  }
  return History(
    byId.values.toList()..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
    activities: activities,
    offline: offline,
  );
}

final historyProvider = FutureProvider<History>((ref) async {
  final repo = ref.watch(sessionRepositoryProvider);
  History? history;
  // Drop a "not uploaded yet" mark once that session uploads, whenever that
  // is (e.g. a retry after signal comes back).
  final uploads = repo.uploaded.listen((id) {
    if (history?.sessions.any((s) => s.id == id && s.pendingUpload) ?? false) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(uploads.cancel);
  return history = await loadHistory(ref.watch(apiClientProvider), repo);
});

/// A past session in full. The server's copy, since it may have been edited
/// on another device, unless this one has changes still to upload; this
/// one's copy without signal.
final pastSessionProvider = FutureProvider.family<Session, String>((
  ref,
  id,
) async {
  final repo = ref.watch(sessionRepositoryProvider);
  final local = await repo.session(id);
  if (local != null && (await repo.pending()).containsKey(id)) return local;
  try {
    return Session.fromJson(
      await ref.watch(apiClientProvider).get('/sessions/$id'),
    );
  } on ApiException catch (e) {
    if (e.statusCode == 0 && local != null) return local;
    rethrow;
  }
});

// Dates

/// Midnight at the start of [time]'s day, in local time.
DateTime dayOf(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// The first day of [day]'s week. [firstDayOfWeek] is 0 for Sunday, 1 for
/// Monday (as in MaterialLocalizations.firstDayOfWeekIndex).
DateTime weekOf(DateTime day, int firstDayOfWeek) {
  final d = dayOf(day);
  return DateTime(
    d.year,
    d.month,
    d.day - (d.weekday % 7 - firstDayOfWeek) % 7,
  );
}

// Logged sets

/// e.g. "12 reps × 3", "Left 30 s × 2 · Right 30 s × 2", "Skipped"
///
/// Weights show in [unit] when given, else as entered.
String describeSets(SessionExercise e, {String? unit, Bands? bands}) {
  if (e.status == 'swapped_out') return 'Swapped out';
  if (e.sets.isEmpty) return e.status == 'skipped' ? 'Skipped' : 'Not done';
  final sets = describeSetList(e.sets, unit: unit, bands: bands);
  return e.status == 'skipped' ? '$sets, then skipped' : sets;
}

/// e.g. "12 reps × 3", "Left 30 s × 2 · Right 30 s × 2"
String describeSetList(List<SetLog> sets, {String? unit, Bands? bands}) {
  final counts = <String, int>{};
  for (final s in sets) {
    counts.update(
      describeSet(s, unit: unit, bands: bands),
      (n) => n + 1,
      ifAbsent: () => 1,
    );
  }
  return [
    for (final MapEntry(key: set, value: n) in counts.entries)
      n > 1 ? '$set × $n' : set,
  ].join(' · ');
}

/// e.g. "Left 12 reps 35 lb", "Green 12 reps", "30 s"; without the side if
/// [withSide] is false. A band is named from [bands].
String describeSet(
  SetLog s, {
  bool withSide = true,
  String? unit,
  Bands? bands,
}) => [
  if (withSide)
    ?switch (s.side) {
      'left' => 'Left',
      'right' => 'Right',
      _ => null,
    },
  if (s.bandId != null) (bands ?? Bands.empty).label(s.bandId),
  if (s.reps != null) '${s.reps} reps',
  if (s.durationS != null) '${s.durationS} s',
  if (s.weight != null) showWeight(s.weight!, s.weightUnit!, unit),
].join(' ');
