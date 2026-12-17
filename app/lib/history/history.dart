/// Finished workouts, for the History tab: the API's list plus any on this
/// phone that haven't uploaded yet.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../activities/activity.dart';
import '../api/api_client.dart';
import '../bands/bands.dart';
import '../editor/draft.dart';
import '../models/resistance.dart';
import '../sessions/flow.dart' show SessionFlow;
import '../sessions/local_store.dart' show OutboxEntry;
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import '../models/hold.dart';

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
    this.refused,
  });

  factory SessionSummary.fromJson(Map<String, dynamic> json) => SessionSummary(
    id: json['id'] as String,
    workoutId: json['workout_id'] as String?,
    name: json['name'] as String,
    status: json['status'] as String,
    startedAt: DateTime.parse(json['started_at'] as String),
    endedAt: json['ended_at'] == null
        ? null
        : DateTime.parse(json['ended_at'] as String),
    exerciseCount: json['exercise_count'] as int,
    exercisesDone: json['exercises_done'] as int,
    // Before the API sent these, whole exercises were all there was.
    roundsPlanned: (json['rounds_planned'] ?? json['exercise_count']) as int,
    roundsDone: (json['rounds_done'] ?? json['exercises_done']) as int,
    cardio: (json['cardio'] ?? false) as bool,
  );

  /// Counted the same way as the API.
  factory SessionSummary.fromSession(
    Session session, {
    required bool pendingUpload,
    Refusal? refused,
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
      refused: refused,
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

  /// Why the server refused it, if it did. It won't be sent again until it
  /// changes.
  final Refusal? refused;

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
  History(
    this.sessions, {
    this.activities = const [],
    this.offline = false,
    this.saved = false,
  });

  /// Newest first.
  final List<SessionSummary> sessions;

  /// Runs and rides imported from Health Connect, newest first.
  final List<ActivitySummary> activities;

  /// The server couldn't be reached: this is what's saved on this phone.
  final bool offline;

  /// What's saved on this phone, while the server answers.
  final bool saved;

  /// Straight from the server, so anything not in it wasn't done.
  bool get upToDate => !offline && !saved;
}

/// Why the server wouldn't take a session.
class Refusal {
  const Refusal(
    this.reason, {
    required this.onServer,
    required this.fixable,
    this.deleted = false,
  });

  /// From the server's [reason] and HTTP [status]; [onServer] if the server
  /// has had a copy.
  factory Refusal.of(String reason, int? status, {required bool onServer}) {
    // The API's words for a session deleted there (e.g. on the web): its copy
    // is gone, and it won't take this one whatever changes. Refusals saved
    // before the status was kept have none; they could only be 409 or 422.
    final deleted =
        (status == 409 || status == null) &&
        reason == 'This session ID is already in use';
    return Refusal(
      reason,
      onServer: onServer && !deleted,
      // A 404: the workout isn't the user's, which no change to it alters.
      fixable: status != 404 && !deleted,
      deleted: deleted,
    );
  }

  /// The server's own words.
  final String reason;

  /// The server has an earlier copy, so only the latest change is missing.
  final bool onServer;

  /// Changing the session can get it taken.
  final bool fixable;

  /// Deleted on the server, so it's only on this phone for good.
  final bool deleted;

  /// What happened and what to do, in a sentence or two.
  String get explanation => deleted
      ? 'It was deleted on another device, so the server won\'t take it. '
            'Delete it here too if you don\'t need it.'
      : [
          onServer
              ? 'The server refused your latest change, so it still has an '
                    'older copy: $reason.'
              : 'The server refused it, so it\'s only on this phone: $reason.',
          if (fixable) 'Changing it tries again.',
        ].join(' ');
}

/// The API's lists ([json]) with this phone's sessions. The phone's copy wins
/// while it's waiting to upload, since it's newer.
Future<History> _withPhone(
  SessionRepository repo,
  Map<String, dynamic>? json, {
  required Map<String, OutboxEntry> pending,
  bool offline = false,
  bool saved = false,
}) async {
  final byId = {
    for (final s in json?['sessions'] as List? ?? const [])
      s['id'] as String: SessionSummary.fromJson(s as Map<String, dynamic>),
  };
  final onServer = await repo.onServer();
  for (final session in await repo.finished()) {
    final waiting = pending.containsKey(session.id);
    // An older list can be missing one that has uploaded since.
    final missing = (offline || saved) && !byId.containsKey(session.id);
    if (waiting || missing) {
      byId[session.id] = SessionSummary.fromSession(
        session,
        pendingUpload: waiting,
        refused: switch (pending[session.id]) {
          OutboxEntry(:final error?, :final status) => Refusal.of(
            error,
            status,
            // Edited from History, it may be in the list without a revision.
            onServer:
                onServer.contains(session.id) || byId.containsKey(session.id),
          ),
          _ => null,
        },
      );
    }
  }
  return History(
    byId.values.toList()..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
    activities: [
      for (final a in json?['activities'] as List? ?? const [])
        ActivitySummary.fromJson(a as Map<String, dynamic>),
    ],
    offline: offline,
    saved: saved,
  );
}

/// Every item of a newest-first list, a page at a time: each asks for those
/// after the last one the server sent. Stops at an empty page. An API from
/// before pages ignores `after` and sends the first page again, ending on the
/// very row asked to start after, which the current API never does: that
/// stops it too. A row that moves between pages (edited elsewhere, or a run
/// imported again) can come twice: it's kept once, and a page of only those
/// doesn't end the list.
Future<List<dynamic>> allPages(
  ApiClient api,
  String path,
  Map<String, String> query, {
  required int pageSize,
}) async {
  final all = <dynamic>[];
  final seen = <String>{};
  String? after;
  while (true) {
    final page = await api.get(
      path,
      query: {...query, 'limit': '$pageSize', 'after': ?after},
    ) as List<dynamic>;
    if (page.isEmpty) return all;
    for (final item in page) {
      if (seen.add((item as Map)['id'] as String)) all.add(item);
    }
    final last = (page.last as Map)['id'] as String;
    if (last == after) return all; // the old API, sending the same page
    after = last;
  }
}

/// The server's history, kept on the phone for next time; the phone's if the
/// server can't be reached.
Future<History> loadHistory(ApiClient api, SessionRepository repo) async {
  // Read before asking: one that uploads meanwhile may not be in the answer.
  final pending = await repo.pending();
  final Map<String, dynamic> json;
  try {
    json = {
      'sessions': await allPages(api, '/sessions', {
        'finished': 'true',
      }, pageSize: 500),
      'activities': await allPages(
        api,
        '/activities',
        const {},
        pageSize: 1000,
      ),
    };
  } on ApiException catch (e) {
    if (!e.isTemporary) rethrow;
    return _withPhone(
      repo,
      await repo.savedHistory(),
      pending: pending,
      offline: true,
    );
  }
  await repo.saveHistory(json);
  return _withPhone(repo, json, pending: pending);
}

/// The server's history. To show it, watch [shownHistoryProvider], which
/// doesn't wait for the server.
final historyProvider = FutureProvider<History>((ref) async {
  ref.watch(todayProvider); // load again on a new day
  final repo = ref.watch(sessionRepositoryProvider);
  History? history;
  // Drop a "not uploaded yet" mark once that session uploads, whenever that
  // is (e.g. a retry after signal comes back).
  final uploads = repo.uploaded.listen((id) {
    if (history?.sessions.any((s) => s.id == id && s.pendingUpload) ?? false) {
      ref.invalidateSelf();
    }
  });
  Timer? retry;
  ref.onDispose(() {
    uploads.cancel();
    retry?.cancel();
  });
  history = await loadHistory(ref.watch(apiClientProvider), repo);
  if (history.offline && ref.mounted) {
    retry = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  }
  return history;
});

/// The history as it was last time, from this phone; null if there's none.
final savedHistoryProvider = FutureProvider<History?>((ref) async {
  final repo = ref.watch(sessionRepositoryProvider);
  final json = await repo.savedHistory();
  if (json == null) return null;
  return _withPhone(repo, json, pending: await repo.pending(), saved: true);
});

/// The history to show: the phone's copy straight away, since the API can
/// take a few seconds to wake up, then the server's.
final shownHistoryProvider = Provider<AsyncValue<History>>((ref) {
  final fresh = ref.watch(historyProvider);
  if (fresh.hasValue || fresh.hasError) return fresh;
  final saved = ref.watch(savedHistoryProvider).value;
  return saved == null ? const AsyncLoading() : AsyncData(saved);
});

/// A past session in full. The server's copy, since it may have been edited
/// on another device, unless this one has changes still to upload; this
/// one's copy without signal.
final pastSessionProvider = FutureProvider.family<Session, String>(
  _pastSession,
);

/// The same, fetched again each time the editor opens: an edit builds on the
/// copy it was made to ([Session.serverRevision]), so a copy kept from
/// earlier, since changed on another device, would get the edit refused.
final editableSessionProvider = FutureProvider.autoDispose
    .family<Session, String>(_pastSession);

Future<Session> _pastSession(Ref ref, String id) async {
  final repo = ref.watch(sessionRepositoryProvider);
  final local = await repo.session(id);
  if (local != null && (await repo.pending()).containsKey(id)) return local;
  try {
    final json = await ref.watch(apiClientProvider).get('/sessions/$id');
    return Session.fromJson(json as Map<String, dynamic>)
      ..serverRevision = json['revision'] as int?;
  } on ApiException catch (e) {
    if (e.isTemporary && local != null) return local;
    rethrow;
  }
}

// Dates

/// The time now. Overridden in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Today, at local midnight. Moves on at midnight; the phone can sleep
/// through that, so the app also checks when it's opened again
/// ([checkToday]).
final todayProvider = Provider<DateTime>((ref) {
  final now = ref.watch(clockProvider)();
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final midnight = Timer(
    tomorrow.difference(now) + const Duration(seconds: 1),
    ref.invalidateSelf,
  );
  ref.onDispose(midnight.cancel);
  return dayOf(now);
});

/// Move [todayProvider] on if the day has changed.
void checkToday(WidgetRef ref) {
  if (dayOf(ref.read(clockProvider)()) != ref.read(todayProvider)) {
    ref.invalidate(todayProvider);
  }
}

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

/// e.g. "Left 12 reps 35 lb kettlebell", "Green 12 reps", "30 s"; without the
/// side if [withSide] is false. A band is named from [bands].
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
  if (s.bandId != null) (bands ?? Bands.empty).fullLabel(s.bandId),
  if (s.reps != null) '${s.reps} reps',
  if (s.durationS case final d?) holdDone(d, withReps: s.reps != null),
  if (s.weight != null)
    ?loadLabel(
      s.resistance,
      weight: showLift(s.resistance, s.weight!, s.weightUnit!, unit),
    )
  else if (s.resistance == loadedBodyweight)
    'BW'
  else if (s.bandId == null)
    ?loadLabel(s.resistance)?.toLowerCase(),
].join(' ');
